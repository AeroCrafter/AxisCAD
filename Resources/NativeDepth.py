"""Change an existing blind round extrusion, preserving its IDs and topology.

Verified 14000 layouts and one 17000 annular extrusion layout saved by SOLIDWORKS 2024.
All distances inside the model are metres. No external template is used.
"""

import hashlib
import json
import math
import os
import re
import struct
import subprocess
import sys
import tempfile
import zlib
from dataclasses import dataclass
from pathlib import Path
from types import SimpleNamespace
from xml.etree import ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))
from Native2025 import (
    BODY,
    CONFIG,
    DISPLAY,
    FEATURES,
    LW,
    TREE,
    _find_toc_record,
    bounds,
    doubles,
    iter_tables,
    partition,
    put,
    read_blocks,
    read_document_bytes,
    read_partition,
)
from sldprt.blocks import find_block

TOOLS = Path.home() / "Library/Application Support/StepRelay/Native"
PART_LIMIT = 512 * 1024


def check(value, message="此零件的结构尚不支持直接修改拉伸。"):
    if not value:
        raise ValueError(message)


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def near(x, y):
    return math.isclose(x, y, rel_tol=1e-9, abs_tol=1e-14)


def similar(a, b):
    return len(a) == len(b) and all(near(x, y) for x, y in zip(a, b))


def unpack(block, limit):
    check(block and 0 < block.expanded <= limit, "缺少原生数据或记录过大。")
    inflater = zlib.decompressobj(-15)
    data = inflater.decompress(block.raw(), block.expanded + 1)
    check(
        inflater.eof and len(data) == block.expanded and zlib.crc32(data) == block.crc,
        "文件内容与目录校验值不符。",
    )
    return data


def rewrite(raw, edits):
    # The trailing directory is not always the largest gap in an assembly.
    doc = read_document_bytes(raw)
    directory = SimpleNamespace(gaps=doc.gaps[-1:])
    blocks = read_blocks(raw)
    buf = bytearray(raw)
    for key, data in edits.items():
        b = find_block(blocks, key)
        toc = _find_toc_record(raw, directory, raw[7], key)
        check(
            b and toc and toc > b.data_offset + b.compressed and sum(x.name == key for x in blocks) == 1,
            "原生目录不唯一。",
        )
        for level in [2, 5] if len(data) > 1024**2 else [9]:
            payload = zlib.compress(data, level, wbits=-15)
            if len(payload) <= b.compressed:
                break
        if len(payload) > b.compressed:
            from NativeStreams import pack

            return pack(raw, edits)
        buf[b.data_offset : b.data_offset + b.compressed] = payload.ljust(b.compressed, b"\0")
        for pos in (b.offset + 10, toc + 14):
            check(struct.unpack_from("<3I", raw, pos) == (b.crc, b.compressed, b.expanded))
            struct.pack_into("<3I", buf, pos, zlib.crc32(data), b.compressed, len(data))
    result = bytes(buf)
    after = read_blocks(result)
    check(
        [(b.name, b.offset, b.compressed) for b in after]
        == [(b.name, b.offset, b.compressed) for b in blocks],
        "记录位置改变。",
    )
    for before, back in zip(blocks, after):
        if back.name in edits:
            check(unpack(back, len(edits[back.name])) == edits[back.name], "写出数据回读不一致。")
        else:
            check(before.raw() == back.raw() and before.crc == back.crc, "未编辑的记录发生变化。")
    return result


# Schema-specific positions of the upper rim, outer cylinder, upper plane,
# inner cylinder and bore rim. The three radii on each side must agree.
# Key = partition byte count, value = first rim, extra bytes before the plane.
LAYOUTS = {
    3227: (1495, 0),
    3321: (1561, 0),
    3845: (1429, 0),
    3955: (1495, 0),
    4049: (1561, 0),
    4055: (1567, 0),
    4239: (1639, 28),
    4403: (1675, 13),
    9779: (1495, 0),
}


@dataclass
class Round:
    height: float
    radius: float
    inner: float
    positions: tuple
    holes: tuple = ()
    sw24: bool = False

    @property
    def tail(self):
        # SW24 writes eight additional bytes after the extrusion and plane data.
        return 8 if self.sw24 else 0

    @property
    def faces(self):
        return (4 if self.inner else 3) + len(self.holes)

    def box(self, height):
        r = self.radius
        return bounds((-r, -r, 0), (r, r, height))

    def mass(self, h, density):
        r, i = self.radius, self.inner
        volume = math.pi * (r * r - i * i) * h
        area = 2 * math.pi * (r + i) * (h + r - i)
        mass = volume * density
        transverse = mass * ((r * r + i * i) / 4 + h * h / 12)
        polar = mass * (r * r + i * i) / 2
        # An equally spaced bolt circle leaves the centroid on the axis.
        for x, y, radius in self.holes:
            removed = math.pi * radius**2 * h
            volume -= removed
            area += 2 * math.pi * radius * (h - radius)
            mass -= removed * density
            polar -= removed * density * (radius**2 / 2 + x * x + y * y)
            transverse -= removed * density * (radius**2 / 4 + h * h / 12 + y * y)
        return (h / 2, volume, area, mass, transverse, transverse, polar)

    def summary(self, raw):
        return {
            "sha": digest(raw),
            "mm": self.height * 1000,
            "outer": self.radius * 2000,
            "bore": self.inner * 2000,
            "volume": self.mass(self.height, 1)[1] * 1e9,
        }


def profile(raw):
    check(len(raw) <= PART_LIMIT)
    blocks = read_blocks(raw)
    get = lambda name: unpack(find_block(blocks, name), 1024**2)
    check(not find_block(blocks, "Contents/Config-1"))
    xml = ET.fromstring(get("swXmlContents/Features"))
    version = xml.get("swVersion")
    check(version in ("14000", "17000") and len(xml.findall("./{*}swModelList/{*}swModel")) == 1)
    sw24 = version == "17000"
    body = get(BODY)
    check(struct.unpack_from("<I", body, 20)[0] in LAYOUTS)
    xt, _, _ = read_partition(body)
    schema = b"SCH_3501210_35102_13006" if sw24 else b"SCH_3201255_32001_13006"
    check(schema in xt[:128] and len(xt) in LAYOUTS and (len(xt) == 4403) == sw24)
    base, extra = LAYOUTS[len(xt)]
    tube = len(xt) > 3321
    positions = (
        (base, base + 329 + extra, base + 559 + extra, base + 891 + 2 * extra, base + 1006 + 2 * extra)
        if tube
        else (base, base + 329, base + 1274)
    )
    if sw24:
        # One insert before the top plane, none before the inner wall.
        positions = (1675, 2017, 2247, 2579, 2694)
    if len(xt) == 9779:
        positions = (*positions[:3], 4482, 4597)
    val = lambda pos: doubles(xt, pos, 1, ">")[0]
    h, r = val(base), val(base + 32)
    inner = val(base + 484 + extra) if tube else 0
    check(0 < h < 10 and 0 <= inner < r < 2 and (not tube or inner > 0))
    for pos in positions:
        check(similar(doubles(xt, pos - 16, 3, ">"), (0, 0, h)))
    check(near(val(base + 156), r) and near(val(base + 385 + extra), r))
    if tube:
        check(near(val(base + 615 + extra), inner) and near(val(positions[-1] + 32), inner))
    holes = []
    if len(xt) == 9779:
        # Eight through holes in the same sketch. Check the paired circle
        # and cylinder records, pitch, rotational symmetry and clearances.
        pitch, radius = val(2316 - 8), val(2316 + 56)
        check(0 < radius < pitch * math.sin(math.pi / 8) and inner < pitch - radius and pitch + radius < r)
        for k in range(8):
            a, b = 2316 + 262 * k, 4826 + 138 * k
            x, y = pitch * math.sin(math.pi * k / 4), pitch * math.cos(math.pi * k / 4)
            check(similar(doubles(xt, a - 16, 6, ">"), (x, y, h, 0, 0, 1)))
            check(similar(doubles(xt, b - 16, 6, ">"), (x, y, h, 0, 0, -1)))
            check(near(val(a + 56), radius) and near(val(b + 32), radius))
            holes.append((x, y, radius))
            positions += (a, b)
    shape = Round(h, r, inner, positions, tuple(holes), sw24)
    lw = get(LW)
    check(similar(doubles(lw, 4, 10), shape.box(h)))
    features = get(FEATURES)
    check(len(features) >= 12000)
    if sw24:
        # Do not advertise edits merely because the partition has the right size.
        start = features.find(b"moProfileFeature_c")
        check(start > 0 and len(lw) == 1405 and near(doubles(features, start + 91, 1)[0], 2 * r))
        check(near(doubles(features, 4164, 1)[0], h / 2) and near(doubles(features, 3923, 1)[0], -0.05 * h))
        check(near(doubles(features, len(features) - 1489, 1)[0], h / 2))
        anchor = doubles(features, len(features) - 1505, 1)[0]
        offset = doubles(features, len(features) - 853, 1)[0]
        check(near(anchor, r + offset))
        check(all(near(doubles(features, len(features) - i, 1)[0], r) for i in (1139, 1115)))
        check(near(doubles(features, len(features) - 942, 1)[0], -r))
    for pos, sign in DEPTH_FIELDS:
        check(near(doubles(features, len(features) - shape.tail + pos, 1)[0], h * sign))
    display = get(DISPLAY)
    cached_profile(display, shape)
    return shape


# D1, its annotation and both signed extent pairs, relative to the end of
# Config-0-ResolvedFeatures. The sketch coordinates precede these records.
DEPTH_FIELDS = ((-1162, 1), (-1091, 1), (-765, -1), (-741, -1), (-603, 1), (-579, 1))


def update_planes(f, lw, old, new, tail=0):
    # Z extent of the two reference planes through the extrusion axis.
    for offset, extent in [(-682, -462), (-296, -92)]:
        at = len(lw) - tail + offset
        box = list(doubles(lw, at, 10))
        check(near(box[2], old / 2) and near(box[5], old * 1.05) and near(box[8], -old * 0.05))
        box[5], box[8] = new * 1.05, -new * 0.05
        put(lw, at, *bounds(box[6:9], box[3:6]))
        at = len(lw) - tail + extent
        check(similar(doubles(lw, at, 2), (0.55 * old, -0.55 * old)))
        put(lw, at, 0.55 * new, -0.55 * new)
    for pos in ((4164,) if tail else (4148, 4150, 4154, 4156, 4170)):
        if similar(doubles(f, pos - 47, 2), (0.55 * old, -0.55 * old)) and near(
            doubles(f, pos, 1)[0], old / 2
        ):
            break
    else:
        raise ValueError("基准面格式尚未验证。")
    for at, ratio in (
        (pos - 47, 0.55),
        (pos - 39, -0.55),
        (pos, 0.5),
        (pos + 317, 1.05),
        (pos + 495, 0.55),
        (pos + 503, -0.55),
        (pos + 558, 0.5),
    ):
        check(near(doubles(f, at, 1)[0], old * ratio))
        put(f, at, new * ratio)


def cached_profile(data, shape):
    # A saved part can retain the display of an earlier size. Identify
    # the two circular strips independently of its live Parasolid data.
    tables = list(iter_tables(data))
    check(len(tables) == shape.faces)
    box = doubles(data, 8, 10)
    if shape.holes:
        check(similar(box, shape.box(box[5])))
        return Round(box[5], shape.radius, shape.inner, (), shape.holes)
    inner = doubles(data, tables[-1].end + 12, 10)[3] if shape.inner else 0
    cached = Round(box[5], box[3], inner, ())
    check(cached.height > 0 and cached.radius > inner >= 0 and similar(box, cached.box(box[5])))
    if shape.inner and (not near(cached.radius, shape.radius) or not near(inner, shape.inner)):
        # Require both cylinder anchors, including the old radius, before
        # replacing a stale annulus. Never infer a changed sketch from a mesh.
        for t, radius in zip(tables[2:], (cached.radius, inner)):
            check(near(doubles(data, t.end + 280, 1)[0], radius))
    else:
        check(near(cached.radius, shape.radius))
    return cached


def redraw(data, shape, old, new, cached=None):
    # Keep the original connectivity, normals, UVs, face IDs and RGB.
    cached = cached or shape
    radii = [(cached.radius, shape.radius)]
    if shape.inner:
        radii.append((cached.inner, shape.inner))
    tables = list(iter_tables(data))
    check(len(tables) == shape.faces, "显示面数量与实体不一致。")
    out = bytearray(data)
    for t in tables:
        start, count = t.descriptors[1]
        face = doubles(data, t.end + 12, 10)
        cx, cy = face[:2]
        if near(cx, 0) and near(cy, 0):
            size = next((dst for src, dst in radii if near(face[3], src)), None)
        else:
            size = next(
                (v for x, y, v in shape.holes if similar((x, y), (cx, cy)) and near(face[3], cx + v)), None
            )
        check(size is not None)
        levels = set()
        for at in range(start, start + count * 12, 12):
            x, y, z = struct.unpack_from("<3f", data, at)
            radius = math.hypot(x, y)
            matches = [(src, dst) for src, dst in radii if abs(radius - src) < 1e-7]
            for hx, hy, hr in shape.holes:
                if abs(math.hypot(x - hx, y - hy) - hr) < 1e-7:
                    matches.append((hr, hr))
            if shape.holes and not matches:
                # The split cap triangles include interior points and chords.
                # Their XY coordinates are unchanged by a pure Z extrusion.
                check(face[6] - 1e-7 <= x <= face[3] + 1e-7 and face[7] - 1e-7 <= y <= face[4] + 1e-7)
                matches = [(0, 0)]
            if not shape.inner and radius == 0:
                matches = [(0, 0)]
            check(len(matches) == 1, "显示半径与实体不一致。")
            src, dst = matches[0]
            if not near(src, dst):
                struct.pack_into("<2f", out, at, x * dst / radius, y * dst / radius)
            top = math.isclose(z, old, rel_tol=1e-6)
            check(top or z == 0, "显示高度与实体不一致。")
            levels.add(int(top))
            if top:
                struct.pack_into("<f", out, at + 8, new)
        check(near(face[5], max(levels) * old) and near(face[8], min(levels) * old))
        original_size = face[3] - cx
        check(
            similar((face[4], face[6], face[7]), (cy + original_size, cx - original_size, cy - original_size))
        )
        put(
            out,
            t.end + 12,
            *bounds((cx - size, cy - size, min(levels) * new), (cx + size, cy + size, max(levels) * new)),
        )
        # The alternate layout stores strip metadata here, not a radius.
        anchor = t.end + 280
        if (
            len(levels) == 2
            and not near(original_size, size)
            and anchor + 8 <= len(data)
            and near(doubles(data, anchor, 1)[0], original_size)
        ):
            put(out, anchor, size)
        # Optional circular edge anchor following the cylinder strip.
        at = t.end + 248
        if len(levels) == 2 and at + 8 <= len(data) and near(doubles(data, at, 1)[0], old):
            put(out, at, new)
    # Additional part/instance envelopes outside the strip tables.
    return bytes(out).replace(struct.pack("<10d", *cached.box(old)), struct.pack("<10d", *shape.box(new)))


def edit_part(raw, shape, new):
    old = shape.height
    check(math.isfinite(new) and 0 < new < 10 and not near(old, new), "请输入不同的有效拉伸深度。")
    blocks = read_blocks(raw)
    keys = (CONFIG, FEATURES, LW, BODY, DISPLAY, "Header2", CONFIG + "-ModelHeader")
    edits = {key: bytearray(unpack(find_block(blocks, key), 1024**2)) for key in keys}
    xt, tag, rest = read_partition(edits[BODY])
    for pos in shape.positions:
        put(xt, pos, new, endian=">")
    edits[BODY] = partition(xt, tag, rest)
    f = edits[FEATURES]
    end = len(f) - shape.tail
    for offset, sign in DEPTH_FIELDS:
        put(f, end + offset, new * sign)
    if shape.sw24:
        put(f, 3923, -0.05 * new)
        put(f, len(f) - 1489, new / 2)
    extra = doubles(f, end - 537, 3)
    if similar(extra, (old, 0, old)):
        put(f, end - 537, new, 0, new)
    else:
        check(similar(extra, (0, 0, 0)))
    update_planes(f, edits[LW], old, new, shape.tail)
    before = doubles(edits[LW], 4, 10)
    for key in (CONFIG, LW, "Header2", CONFIG + "-ModelHeader"):
        needle = struct.pack("<10d", *before)
        check(needle in edits[key])
        edits[key] = edits[key].replace(needle, struct.pack("<10d", *shape.box(new)))
    cfg = edits[CONFIG]
    count = 0
    for offset in (-743, -473, -469):
        at = len(cfg) + offset - 8
        values = doubles(cfg, at, 7)
        if not near(values[1], shape.mass(old, 1)[1]):
            continue
        density = values[3] / values[1]
        check(0 < density < 1e7 and similar(values, shape.mass(old, density)), "质量记录与实体不一致。")
        put(cfg, at, *shape.mass(new, density))
        count += 1
    check(count > 0)
    cached = doubles(edits[DISPLAY], 8, 10)
    source = cached_profile(bytes(edits[DISPLAY]), shape)
    edits[DISPLAY] = redraw(bytes(edits[DISPLAY]), shape, cached[5], new, source).replace(
        struct.pack("<10d", *cached), struct.pack("<10d", *shape.box(new))
    )
    display = cached_profile(edits[DISPLAY], shape)
    check(similar((display.height, display.radius, display.inner), (new, shape.radius, shape.inner)))
    result = rewrite(raw, edits)
    back = profile(result)
    check((back.height, back.radius, back.inner) == (new, shape.radius, shape.inner))
    return result


def read_history(path):
    exe = TOOLS / "swx_features"
    if not exe.is_file():
        return []
    try:
        output = subprocess.run(
            [exe, "--dimensions", path], check=True, capture_output=True, timeout=60
        ).stdout.decode("utf8", "replace")
    except (OSError, subprocess.SubprocessError):
        return []
    rows, lookup = [], {}
    configuration = ""
    for line in output.splitlines():
        cells = line.split("\t")
        if len(cells) < 3:
            continue
        kind, key, name = cells[:3]
        if kind == "configuration":
            configuration = name
            lookup = {}
        elif kind == "feature" and len(cells) >= 5:
            entry = {
                "number": key,
                "name": name,
                "type": cells[3],
                "state": cells[4],
                "config": configuration,
                "dimensions": [],
            }
            lookup[key] = entry
            rows.append(entry)
        elif key in lookup and kind == "dimension" and len(cells) >= 5:
            try:
                value, unit = float(cells[3]), cells[4]
                if math.isfinite(value):
                    lookup[key]["dimensions"].append({"name": name, "value": value, "unit": unit})
            except ValueError:
                continue
        elif key in lookup and kind == "extrusion":
            lookup[key]["end"] = name
    return rows


def checked_tree(path, shape):
    rows = read_history(path)
    check(rows, "缺少本机 swx_features 或特征树读取失败。未写入。")
    active = [
        item
        for item in rows
        if "Folder" not in item["type"]
        and item["type"] not in ("moRefPlane_c", "moOriginProfileFeature_c", "moDetailCabinet_c")
    ]
    check(
        [e["type"] for e in active] == ["moProfileFeature_c", "moExtrusion_c"]
        and all(e["state"] == "active" for e in active)
        and active[-1].get("end") == "blind"
    )
    dims = active[-1]["dimensions"]
    check(
        len(dims) == 1
        and dims[0]["name"] == "D1"
        and dims[0]["unit"] == "m"
        and near(dims[0]["value"], shape.height),
        "特征树与实体尺寸不一致。",
    )
    return rows


def annotate(source, info):
    """Offer potential edits by inspecting local references, never a swPath."""
    if source.suffix.lower() == ".sldprt":
        if not info.get("history"):
            info["history"] = read_history(source)
        paths = [source]
    else:
        paths = {Path(i["part"]) for i in info["items"] if i.get("part") and i.get("placement")}
    editable = {}
    if (TOOLS / "swx_features").is_file():
        for part in paths:
            try:
                if (
                    part.parent.resolve() != source.parent.resolve()
                    or part.is_symlink()
                    or not part.is_file()
                    or part.stat().st_size > 32 * 1024**2
                ):
                    continue
                raw = part.read_bytes()
                from NativeImportCache import describe

                history = (
                    info.get("history")
                    if part == source
                    else info.get("catalog", {}).get(part.name.casefold())
                )
                if history and "curves" in history[0]:
                    if not any(r.get("curves") for r in history) and any(
                        r["type"] == "moMBimport_c" for r in history
                    ):
                        entry = describe(raw, history)
                    else:
                        entry = describe(raw, history, source=part)
                    if entry.get("fields"):
                        editable[str(part)] = entry
                    continue
                # The basic reader on older macOS can still validate a blind
                # extrusion. Do not advertise unsupported sketch parameters.
                shape = profile(raw)
                history = checked_tree(part, shape)
                from NativeDimensions import controls

                fields = [f for f in controls(shape, history) if f["key"] == "height"]
                if fields:
                    editable[str(part)] = {**shape.summary(raw), "fields": fields, "basic": True}
                    if part != source:
                        info.setdefault("catalog", {})[part.name.casefold()] = history
            except (
                OSError,
                ValueError,
                RuntimeError,
                KeyError,
                IndexError,
                ImportError,
                OverflowError,
                struct.error,
                zlib.error,
                ET.ParseError,
            ):
                continue
    info["editable"] = editable


def tree_files(tree):
    return {
        f.get("id"): f.get("swPath", "").replace(chr(92), "/").rsplit("/", 1)[-1].casefold()
        for f in tree.findall("./{*}swHeader/{*}swFile")
    }


def tree_bytes(blocks):
    return unpack(find_block(blocks, TREE), 32 * 1024**2)


def edit_assembly(raw, part, shape, new, path, plan):
    from AssemblyReader import DisplayLists
    from NativeBores import Perforated, reshape, verify_cached_faces
    import NativeImported
    import NativeExtruded
    from NativeDimensions import Plate, plate_mesh

    blocks = read_blocks(raw)
    if not find_block(blocks, TREE):
        return raw
    xml = tree_bytes(blocks)
    tree = ET.fromstring(xml)
    files = tree_files(tree)
    key = part.name.casefold()
    if key not in files.values():
        return raw
    check(
        list(files.values()).count(key) == 1 and not find_block(blocks, "FaceTessellations/Directory"),
        "此装配引用不唯一或包含另一种显示目录。",
    )
    models = [m for m in tree.findall("./{*}swModelList/{*}swModel") if files.get(m.get("swFileRef")) == key]
    config = str(getattr(shape, "config", 0))
    check(len(models) == 1 and models[0].get("swConfigurationId") == config, "零件配置不唯一。")
    if config != "0":
        check(models[0].get("swConfigurationName") == shape.name, "装配与零件的配置名称不符。")
    model = models[0]
    original = model.get("swBoundingBox", "").split()
    # An internal bore may have a complete face cache but no XML bounds.
    # Keep the XML byte-identical in that case. Validate every face below.
    verify_faces = model.get("swBoundingBox") is None and isinstance(shape, Perforated)
    if verify_faces:
        check(shape.envelope == new.envelope)
        updated = xml
    else:
        check(len(original) == 6, "装配没有保存可核验的零件边界，无法更新引用。")
        expected = shape.box(shape.height)
        # The part can intentionally hide a clearance solid while an assembly
        # stores all of its faces. Keep the original scope of the XML box.
        visible = getattr(shape, "visible", ())
        visible_only = bool(visible) and similar(tuple(map(float, original)), visible[6:9] + visible[3:6])
        check(
            visible_only or similar(tuple(map(float, original)), expected[6:9] + expected[3:6]), "装配中的零件尺寸已经不同。"
        )
        # Keep all literal XML including namespaces, unrelated attributes and order.
        # Change this part's envelope and only the instances selected by the solver.
        box = new.visible if visible_only else new.box(new.height)
        extents = [v if near(float(v), q) else repr(q) for v, q in zip(original, box[6:9] + box[3:6])]
        hits = 0

        def change(match):
            nonlocal hits
            node = match.group()
            if not re.search(rb'\bid="' + re.escape(model.get("id").encode()) + rb'"', node):
                return node
            hits += 1
            value = " ".join(extents).encode()
            return re.sub(rb'swBoundingBox="[^"]*"', b'swBoundingBox="' + value + b'"', node)

        updated = re.sub(rb"<swModel\s[^>]*>", change, xml)
        check(hits == 1)
        model.set("swBoundingBox", " ".join(extents))
        check(ET.tostring(ET.fromstring(updated)) == ET.tostring(tree), "装配引用或位置发生变化。")
    display = DisplayLists(blocks, None)
    check(display.block and display.block.expanded <= 256 * 1024**2)
    display.index()
    check(zlib.crc32(display.data) == display.block.crc)
    pixels = bytearray(display.data)
    changed = 0
    regions = display.sections.get(key, [])
    if not regions and isinstance(shape, Perforated):
        # An assembly can retain its old display key after a part was renamed.
        # Require matching creation IDs, a single unclaimed old key and the
        # complete face/vertex fingerprint of the actual referenced part.
        from NativeLinks import local_file, feature_xml
        from SWAppearance import strings

        primary = local_file(feature_xml(part.read_bytes()))
        ref_id = model.get("swFileRef")
        saved_file = next((m for m in tree.findall("./{*}swHeader/{*}swFile") if m.get("id") == ref_id), None)
        if (
            primary is not None
            and saved_file is not None
            and primary.get("swCreationTime")
            and primary.get("swCreationTime") == saved_file.get("swCreationTime")
        ):
            part_data = unpack(find_block(read_blocks(part.read_bytes()), DISPLAY), 128 * 1024**2)

            def fingerprint(section):
                # Equivalent strip triangulations can enumerate a round
                # wall in the opposite order. Require the complete set of
                # local points on each face, independent of that ordering.
                entries = []
                for t in iter_tables(section):
                    first, n = t.descriptors[1]
                    entries.append(
                        (
                            tuple(round(x, 10) for x in doubles(section, t.end + 12, 10)),
                            n,
                            digest(
                                b"".join(
                                    sorted(
                                        {
                                            struct.pack("<3d", *(round(x, 12) or 0.0 for x in point))
                                            for point in struct.iter_unpack(
                                                "<3f", section[first : first + n * 12]
                                            )
                                        }
                                    )
                                )
                            ),
                        )
                    )
                return sorted(entries)

            original_print = fingerprint(part_data)

            def matches_display(section):
                actual = fingerprint(section)
                if hasattr(shape, "match_cache"):
                    return shape.match_cache(original_print, actual)
                return original_print == actual

            matches = [
                (a, b)
                for k, pairs in display.sections.items()
                if k.endswith(".sldprt") and k not in files.values()
                for a, b in pairs
                if original_print
                and b - a >= 128
                and (
                    config == "0"
                    or any(name == shape.name for _, _, name in strings(display.data, a, min(b, a + 2048)))
                )
                and matches_display(display.data[a:b])
            ]
            if len(matches) == 1:
                regions = matches
    for a, b in regions:
        section = display.data[a:b]
        if not next(iter_tables(section), None):
            continue
        if isinstance(shape, Perforated):
            if verify_faces:
                verify_cached_faces(section, shape)
            if hasattr(shape, "reshape"):
                changed_section = shape.reshape(section, new)
            elif isinstance(shape, (NativeImported.SplitBody, NativeExtruded.SolidFeature)):
                changed_section = NativeImported.reshape(section, shape, new)
            else:
                changed_section = reshape(section, shape, new)
        elif isinstance(shape, Plate):
            from NativeParameters import no_inversions

            changed_section = plate_mesh(section, shape, new)
            no_inversions(section, changed_section)
        else:
            changed_section = redraw(section, new, shape.height, new.height, shape)
        check(len(changed_section) == b - a)
        pixels[a:b] = changed_section
        changed += 1
    if not changed and isinstance(shape, Perforated) and not plan.active and updated == xml:
        # Some parents only repeat short reference headers. Never rewrite these
        # as a mesh. Require every direct owning assembly to rebuild its copy.
        segments = display.sections.get(key, [])
        hosts = [
            m
            for m in tree.findall("./{*}swModelList/{*}swModel")
            if any(r.get("swModelRef") == model.get("id") for r in m.findall("{*}swReference"))
        ]
        parents = {files.get(m.get("swFileRef")) for m in hosts}
        if (
            segments
            and all(0 < b - a < 1024 for a, b in segments)
            and parents
            and all(
                name and name.endswith(".sldasm") and name != path.name.casefold() and name in plan.paths
                for name in parents
            )
        ):
            plan.required_caches.update((name, key) for name in parents)
            return raw
    check(changed == 1, "装配中没有唯一的本地显示记录，未修改。")
    plan.written_caches.add((path.name.casefold(), key))
    edits = {TREE: updated, DISPLAY: pixels}
    plan.apply(path, raw, tree, model.get("id"), display.data, edits)
    del display
    if edits[TREE] == xml:
        del edits[TREE]
    return rewrite(raw, edits)


def project_files(source, raw):
    """Follow only native, unambiguous same-folder references. Never open an absolute model path."""
    local = {}
    for p in source.parent.iterdir():
        if p.suffix.casefold() in (".sldprt", ".sldasm") and not p.is_symlink() and p.is_file():
            local.setdefault(p.name.casefold(), []).append(p)
    queue, seen = [source], set()
    while queue:
        p = queue.pop()
        if p in seen:
            continue
        seen.add(p)
        check(len(seen) <= 2500, "装配引用过多。")
        if p.suffix.lower() != ".sldasm":
            continue
        blocks = read_blocks(raw if p == source else p.read_bytes())
        if not find_block(blocks, TREE):
            continue
        for name in set(tree_files(ET.fromstring(tree_bytes(blocks))).values()):
            found = local.get(name, [])
            check(len(found) < 2, "遇到同名零件，无法确定引用。")
            if found:
                queue.append(found[0])
    return sorted(seen)


def save(source, target, job):
    """Write into a new location. All references keep their relative names."""
    source = source.absolute()
    if "drive" in job:
        from NativeDrive import with_part

        return with_part(source, target.absolute(), job)
    if "component" in job and "part" not in job:
        import NativeInline

        return NativeInline.save(source, target, job)
    part = Path(job["part"]).absolute()
    assembly = source.suffix.lower() == ".sldasm"
    check(
        source.is_file()
        and not source.is_symlink()
        and part.is_file()
        and not part.is_symlink()
        and part.parent == source.parent
        and part.suffix.lower() == ".sldprt"
        and (assembly or part == source)
    )
    check(not os.path.lexists(target), "保存位置已存在，请另选位置。")
    original = source.read_bytes()
    data = part.read_bytes() if assembly else original
    check(
        digest(data) == job["partSHA"] and digest(original) == job["sourceSHA"],
        "读取后源文件已改变，请重新打开。",
    )
    from NativeDimensions import change, check_tree
    from NativeSolve import Plan

    detailed = "fields" in job
    if detailed:
        shape, new, result, history = change(part, data, job["fields"])
    else:
        shape = profile(data)
        history = checked_tree(part, shape)
        result = edit_part(data, shape, float(job["mm"]) / 1000)
        new = profile(result)
    files = project_files(source, original) if assembly else [part]
    check(part in files, "此零件不属于当前装配。")
    from NativeLinks import linked_parts

    sketch_only = getattr(shape, "sketch_only", False)
    links = linked_parts(files, part, shape, new, result) if assembly and not sketch_only else {}
    plan = Plan(files, part, shape, new)
    check(assembly or target.suffix.lower() == ".sldprt", "请选择 SLDPRT 文件。")
    with tempfile.TemporaryDirectory(prefix=".axiscad-", dir=target.parent) as tmp:
        folder = Path(tmp) / "native"
        folder.mkdir()
        copy = folder / (part.name if assembly else target.name)
        copy.write_bytes(result)
        check(copy.read_bytes() == result, "零件副本校验失败。")
        if detailed:
            check_tree(copy, history)
        else:
            history_after = checked_tree(copy, profile(copy.read_bytes()))
            for feature in history:
                if feature["type"] == "moExtrusion_c":
                    feature["dimensions"][0]["value"] = new.height
            check(history == history_after, "回读时原始特征有差异。")
        touched = []
        for path in files:
            if path == part:
                continue
            before = original if path == source else path.read_bytes()
            after = (
                edit_assembly(before, part, shape, new, path, plan)
                if path.suffix.lower() == ".sldasm" and not sketch_only
                else before
            )
            if path in links:
                _, _, after, previous = links[path]
                check(digest(before) == previous, "镜像件已变化，请重新打开。")
            elif path.suffix.lower() == ".sldasm":
                for child, (start, end, _, _) in links.items():
                    after = edit_assembly(after, child, start, end, path, plan)
            if after != before:
                touched.append(path.name)
            dest = folder / path.name
            dest.write_bytes(after)
            check(digest(dest.read_bytes()) == digest(after))
        for member, (_, _, _, previous) in links.items():
            check(digest(member.read_bytes()) == previous, "保存期间镜像件已变化。")
        plan.verify(folder)
        if sketch_only:
            check(not touched and not plan.active, "独立草图不应引起装配变化。")
        else:
            check(not assembly or source.name in touched, "未找到总装中的零件记录。")
        check(
            digest(part.read_bytes()) == job["partSHA"] and digest(source.read_bytes()) == job["sourceSHA"],
            "保存期间原件已改变，请重新打开。",
        )
        # A concurrent save cannot replace another document or an empty folder.
        import ctypes

        rename = ctypes.CDLL(None, use_errno=True).renamex_np
        if rename(os.fsencode(folder if assembly else copy), os.fsencode(target), 4) != 0:  # RENAME_EXCL
            raise OSError(ctypes.get_errno(), "无法在所选位置新建副本。")
    summary = new.summary(result) if isinstance(new, Round) else {"sha": digest(result)}
    if hasattr(new, "volume"):
        summary["volume"] = new.volume() * 1e9
    return dict(
        files=len(files),
        updated=touched,
        sketchOnly=sketch_only,
        solved=plan.report,
        gearChecks=plan.gears,
        mateInfo=plan.summary(),
        mirrored=[p.name for p in links],
        **summary,
    )


if __name__ == "__main__":
    sys.modules["NativeDepth"] = sys.modules[__name__]
    try:
        print(
            json.dumps(save(Path(sys.argv[2]), Path(sys.argv[3]), json.load(sys.stdin)), ensure_ascii=False)
        )
    except (
        ValueError,
        KeyError,
        OSError,
        RuntimeError,
        IndexError,
        OverflowError,
        struct.error,
        zlib.error,
        ET.ParseError,
    ) as exc:
        sys.exit(str(exc)[:280])
