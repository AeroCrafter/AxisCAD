"""Local edit transactions for existing saved SOLIDWORKS parameters."""

import hashlib
import json
import math
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path, PureWindowsPath
from xml.etree import ElementTree as ET

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "StepRelayNative.pyz")]
import SWMotion as motion
from sldprt.assembly import read_directory
from sldprt.savedmesh import iter_tables, mesh_from_tables
from swformat.chunks.toc import _find_toc_record
from swformat.io.reader import read_document_bytes
from swformat.io.writer import serialize_with_toc
from SWProfile import BODY, DISPLAY, FEATURES, detect, require

TOOLS = Path.home() / "Library/Application Support/StepRelay/Native"
DIR = "FaceTessellations/Directory"


def sha(b):
    return hashlib.sha256(b).hexdigest()


def read(file):
    require(
        file.is_file()
        and not file.is_symlink()
        and 32 < file.stat().st_size <= 128 * 1024**2,
        "源文件不可用或过大。",
    )
    return file.read_bytes()


def streams(b):
    doc = read_document_bytes(b)
    require(sum(c.usz for c in doc.chunks) < 350 * 1024**2, "文件展开后过大。")
    s = doc.streams()
    require(
        len(s) == len(doc.chunks)
        and not any(re.match(r"Contents/Config-[1-9]", k) for k in s),
        "仅支持单配置。",
    )
    return s


def rewrite(raw, changes):
    # Keep the exact stream spans, update both header and directory, and compare
    # all saved streams, including the ones outside the permitted edit set.
    doc = read_document_bytes(raw)
    before = doc.streams()
    for c in doc.chunks:
        if c.name in changes:
            c.modified_payload = changes[c.name]
    buf = bytearray(serialize_with_toc(doc, level=9))
    for c in doc.chunks:
        if c.name not in changes:
            continue
        toc = _find_toc_record(buf, doc, buf[7], c.name)
        require(toc is not None and toc > c.offset)
        for start in (c.offset, toc):
            require(
                struct.unpack_from("<I", buf, start + 14)[0]
                == zlib.crc32(before[c.name])
            )
            struct.pack_into("<I", buf, start + 14, zlib.crc32(changes[c.name]))
    result = bytes(buf)
    new = read_document_bytes(result)
    require(new.streams() == before | changes, "原生数据回读失败。")
    for c, d in zip(doc.chunks, new.chunks, strict=True):
        require((c.offset, c.csz, c.name) == (d.offset, d.csz, d.name))
        if c.name not in changes:
            require(c.raw_bytes() == d.raw_bytes(), "非目标记录被修改。")
    return result


def table(path, mates=False):
    args = (
        [TOOLS / "mates", path]
        if mates
        else [TOOLS / "swx_features", "--dimensions", path]
    )
    data = subprocess.check_output(args, text=True, stderr=subprocess.PIPE, timeout=90)
    return [
        row.split("\t")
        for row in data.splitlines()
        if row and not row.startswith("file\t")
    ]


def inventory(path):
    return table(path)


def profile(path, raw):
    slot = detect(streams(raw))
    rows = inventory(path)
    sketches = [
        r
        for r in rows
        if r[0] == "feature" and r[3] == "moProfileFeature_c" and r[4] == "active"
    ]
    extrusions = [
        r
        for r in rows
        if r[0] == "feature" and r[3] == "moExtrusion_c" and r[4] == "active"
    ]
    require(len(sketches) == len(extrusions) == 1, "未找到唯一的活动草图和拉伸。")
    return {
        "title": path.stem,
        "path": str(path),
        "sketch": sketches[0][2],
        "number": sketches[0][1],
        "sha": sha(raw),
        "fields": slot.parameters(),
    }


# The separately installed geometry checker runs out of process. Feed the
# native part to its in-memory B-rep API with no output paths or file writer.
_BODY_CHECK = """
import json, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from sld2step import convert_file
report = convert_file(Path(sys.argv[2]), out=None, glb=None)
print(json.dumps({"bodies": report.bodies, "errors": report.errors,
                  "geom_checks": report.geom_checks}, allow_nan=False))
"""


def mass(path):
    with tempfile.TemporaryDirectory() as tmp:
        out = subprocess.check_output(
            [TOOLS / "py/bin/python", "-IB", "-c", _BODY_CHECK,
             TOOLS / "sld2step", path.resolve(strict=True)],
            cwd=tmp,
            stderr=subprocess.PIPE,
            text=True,
            timeout=240,
        )
        require(not list(Path(tmp).iterdir()), "实体校验产生了意外文件，已停止。")
    info = json.loads(out.strip().splitlines()[-1])
    require(
        len(info["bodies"]) == 1
        and not info["errors"]
        and not any(t.get("bad") for t in info.get("geom_checks", {}).values())
    )
    body = info["bodies"][0]
    require(
        body["valid"] and body["solids"] == 1 and not body["face_errors"],
        "修改后的实体无效。",
    )
    return body


def no_inversions(before, after):
    def mesh(b):
        return mesh_from_tables(b, list(iter_tables(b)))

    a, b = mesh(before), mesh(after)
    require(
        a.triangles == b.triangles and len(a.vertices) == len(b.vertices),
        "新尺寸会合并顶点。",
    )

    def normal(mesh, t):
        p, q, r = [mesh.vertices[i] for i in t]
        u, v = motion.vector(q, p), motion.vector(r, p)
        return [u[i - 2] * v[i - 1] - u[i - 1] * v[i - 2] for i in range(3)]

    for t in a.triangles:
        n = normal(a, t)
        if math.hypot(*n) > 1.0e-9:
            require(
                motion.dot(n, normal(b, t)) > 0,
                "新尺寸会使三角面翻转或与周围轮廓相交，请缩小改动。",
            )


def save_part(path, output, edit):
    raw = read(path)
    require(sha(raw) == edit["sha"], "零件已在其他窗口中修改，请重新打开。")
    s = streams(raw)
    slot = detect(s)
    target = slot.target(edit["dimensions"])
    new_mesh = slot.mesh(s[DISPLAY], target)
    no_inversions(s[DISPLAY], new_mesh)
    data = rewrite(
        raw,
        {
            FEATURES: slot.sketch(s[FEATURES], target),
            BODY: slot.body(s[BODY], target),
            DISPLAY: new_mesh,
        },
    )
    output.write_bytes(data)
    saved = read(output)
    require(
        data == saved and inventory(path) == inventory(output), "特征树检查未通过。"
    )
    values = detect(streams(saved)).dims
    require(
        values.keys() == slot.dims.keys()
        and all(abs(t[1] - target[t[0]]) < 1.0e-10 for t in values.values())
    )
    before, after = mass(path), mass(output)
    delta = (
        (math.prod(target) - (slot.x[1] - slot.x[0]) * (slot.y[1] - slot.y[0]))
        * (slot.roof - slot.floor)
        * 1.0e9
    )
    require(
        before["edges"] == after["edges"]
        and before["faces"] == after["faces"]
        and abs(before["volume_mm3"] - after["volume_mm3"] - delta) < 1.0e-4,
        "实体体积或拓扑和草图不符。",
    )
    require(raw == read(path), "保存时源零件被修改。")
    return slot, target


def assembly_files(source, s):
    source = source.resolve(strict=True)
    root = ET.fromstring(s[motion.TREE])
    files = {
        f.get("id"): PureWindowsPath(f.get("swPath", ""))
        for f in root.findall("./{*}swHeader/{*}swFile")
    }
    config = root.find("./{*}swConfigurationList/{*}swConfiguration")
    models = root.findall("./{*}swModelList/{*}swModel")
    head = next(m for m in models if m.get("id") == config.get("swModelRef"))
    top = head.get("swFileRef")
    require(0 < len(files) <= 500 and top in files)
    # Local references only. Strip the entire stored drive and root. A sibling
    # Prop Designs folder is also a local library recognised by StepRelay.
    base = source.parent
    library = "Prop Designs"
    mapping = {top: (source, Path(base.name) / source.name)}
    for k, hint in files.items():
        if k == top:
            continue
        require(
            hint.suffix.lower() in (".sldasm", ".sldprt")
            and ".." not in hint.parts
            and not hint.name.startswith(".")
        )
        choices = []
        if hint.is_relative_to(files[top].parent):
            choices.append(base / Path(*hint.relative_to(files[top].parent).parts))
        if library in hint.parts:
            choices.extend(
                r / Path(*hint.parts[hint.parts.index(library) :])
                for r in list(base.parents)[:2]
            )
        choices.append(base / hint.name)
        options = set()
        for f in choices:
            if not f.is_file() or f.is_symlink():
                continue
            require(
                f == f.resolve()
                and (
                    f.is_relative_to(base)
                    or any(
                        f.is_relative_to(r / library) for r in list(base.parents)[:2]
                    )
                )
            )
            options.add(f)
        require(len(options) == 1, f"缺少或无法唯一定位引用 {hint.name}。")
        f = options.pop()
        dest = (
            Path(base.name) / f.relative_to(base)
            if f.is_relative_to(base)
            else Path(*hint.parts[hint.parts.index(library) :])
        )
        mapping[k] = f, dest
    require(len({str(d).casefold() for _, d in mapping.values()}) == len(mapping))
    require(
        sum(f.stat().st_size for f, _ in mapping.values()) < 1024**3,
        "装配包超过 1 GB。",
    )
    return mapping


def cached(s, file_id, slot, target):
    root = ET.fromstring(s[motion.TREE])
    models = {
        m.get("id"): m
        for m in root.findall("./{*}swModelList/{*}swModel")
        if m.get("swFileRef") == file_id
    }
    names = {
        name: models[ref.get("swModelRef")]
        for name, ref in motion.references(s[motion.TREE]).items()
        if ref.get("swModelRef") in models
    }
    entries = read_directory(s[DIR])
    matched = [e for e in entries if e.name.split("@")[0] in names]
    require(len(matched) == len(names) > 0, "找不到零件对应的顶层装配缓存。")
    result = {}
    for e in matched:
        require(
            str(e.stamp) == names[e.name.split("@")[0]].get("swLastModifiedStamp")
            and e.config == 0,
            "零件与装配缓存版本不一致。",
        )
        key = "FaceTessellations/" + e.chunk
        data = result.get(key, s[key])
        starts = {}
        for row in entries:
            if row.chunk == e.chunk:
                marker = struct.pack("<I", row.index) + bytes.fromhex(row.id)
                at = data.find(marker)
                if at >= 0 and data.find(marker, at + 1) < 0:
                    starts[row.name] = at
        require(e.name in starts)
        start = starts[e.name]
        end = min((i for i in starts.values() if i > start), default=len(data))
        changed = slot.mesh(data[start:end], target)
        result[key] = data[:start] + changed + data[end:]
    return result


def survey(source, raw):
    result = {"sha": sha(raw), "profiles": [], "slides": [], "notes": []}
    if source.suffix.lower() == ".sldprt":
        result["profiles"].append(profile(source, raw) | {"id": "part"})
        return result
    s = streams(raw)
    require(DIR in s and motion.MATES in s, "此装配缺少可验证的面片或配合记录。")
    slides = motion.inspect(s, table(source, True))
    result["slides"] = [v.info() for v in slides.values()]
    for key, (path, _) in assembly_files(source, s).items():
        if path.suffix.lower() != ".sldprt" or path.stat().st_size > 1024**2:
            continue
        try:
            candidate = profile(path, read(path))
        except (
            KeyError,
            ValueError,
            struct.error,
            zlib.error,
            subprocess.SubprocessError,
        ):
            continue
        result["profiles"].append(candidate | {"id": key})
    return result


def verify_mates(path, new, old, edits):
    fresh = table(path, True)
    expected = []
    for row in old:
        data = row[:]
        if str(row[0]) in edits:
            data[4] = "suppressed" if edits[str(row[0])] else "active"
        expected.append(data)
    require(fresh == expected, "配合状态或顺序不一致。")
    slides = motion.inspect(new, fresh)
    for key, gap in edits.items():
        require(
            int(key) in slides and abs(slides[int(key)].gap * 1000 - gap) < 1.0e-6,
            "重开后轴向位置不一致。",
        )


def save_assembly(source, folder, raw, job):
    s = streams(raw)
    files = assembly_files(source, s)
    before = table(source, True)
    edits = {}
    hashes = {k: sha(read(f)) for k, (f, _) in files.items()}
    require(hashes == job["references"], "引用文件发生变化，请重新打开。")
    parts = job.get("parts", {})
    require(parts.keys() <= files.keys())
    for key, (f, dest) in files.items():
        dst = folder / dest
        dst.parent.mkdir(exist_ok=True, parents=True)
        if f == source:
            output = dst
        elif key in parts:
            require(f.suffix.lower() == ".sldprt")
            slot, target = save_part(f, dst, parts[key])
            edits.update(cached(s | edits, key, slot, target))
        else:
            shutil.copyfile(f, dst)
            require(sha(read(dst)) == hashes[key])
    gaps = job.get("gaps", {})
    for key, gap in gaps.items():
        options = motion.inspect(s | edits, before)
        require(str(int(key)) == key and int(key) in options, "配合不再支持轴向定位。")
        edits.update(options[int(key)].solve(s | edits, gap))
        before = [
            r[:4] + ["suppressed" if gap else "active"] + r[5:] if r[0] == key else r
            for r in before
        ]
    require(edits, "请先修改尺寸或配合。")
    data = rewrite(raw, edits)
    output.write_bytes(data)
    back = read(output)
    require(
        back == data and inventory(source) == inventory(output),
        "装配特征树检查未通过。",
    )
    verify_mates(output, streams(back), table(source, True), gaps)
    for k, (f, _) in files.items():
        require(sha(read(f)) == hashes[k], "保存期间引用文件已变化。")
    return output


def execute(source, target, job, mode):
    require(source.suffix.lower() in (".sldprt", ".sldasm") and not source.is_symlink())
    source = source.resolve(strict=True)
    raw = read(source)
    require(sha(raw) == job["sha"], "源文件已更改，请重新打开。")
    require(not os.path.lexists(target), "请选择未使用的新名称。")
    if mode == "inspect":
        result = survey(source, raw)
        if source.suffix.lower() == ".sldasm":
            result["references"] = {
                k: sha(read(f))
                for k, (f, _) in assembly_files(source, streams(raw)).items()
            }
        with target.open("x", encoding="utf8") as file:
            json.dump(result, file, ensure_ascii=False, allow_nan=False)
        return
    require(mode == "write")
    with tempfile.TemporaryDirectory(prefix=".axis-edit-", dir=target.parent) as tmp:
        if source.suffix.lower() == ".sldprt":
            require(
                target.suffix.lower() == ".sldprt" and set(job["parts"]) == {"part"}
            )
            temp = Path(tmp) / source.name
            save_part(source, temp, job["parts"]["part"])
            with target.open("xb") as output:
                output.write(read(temp))
        else:
            temp = Path(tmp) / "project"
            save_assembly(source, temp, raw, job)
            require(not os.path.lexists(target))
            temp.rename(target)


if __name__ == "__main__":
    try:
        _, cmd, mode, source, target = sys.argv
        require(cmd == "parameters")
        execute(Path(source), Path(target), json.load(sys.stdin), mode)
    except Exception as e:  # noqa: BLE001 - surface decoder errors at the CLI boundary
        print(str(e) or "无法验证此文件的记录结构，未写出。", file=sys.stderr)
        sys.exit(1)
