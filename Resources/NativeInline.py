"""Edit a native virtual component and all identical copies in its owners.

The component key is always a leaf taken from the assembly, never a path from
the user's file. The display list is owned by each assembly, not the part.
"""

import ctypes
import os
import re
import struct
import tempfile
import zlib
from pathlib import Path

import NativeDepth as nd
import NativeFeatureReader as fr
import NativeImported as imported
import NativeStreams
from NativeDepth import check
from sldprt.blocks import read_blocks


def section(display, key):
    if display.data is None:
        display.index()
    records = []
    for a, b in display.sections.get(key, []):
        data = display.data[a:b]
        if next(nd.iter_tables(data), None) is not None:
            records.append((a, b))
    check(len(records) <= 1, "内嵌零件对应多个局部几何缓存。")
    if not records:
        return None
    a, b = records[0]
    return a, b, display.data[a:b]


def annotate(embedded, display, info):
    for key, history in info.get("catalog", {}).items():
        if key not in embedded or info.get("lineage", {}).get(key, {}).get("kind") != "导入实体":
            continue
        try:
            data = nd.unpack(embedded[key], 32 * 1024**2)
            saved = section(display, key)
            if not saved:
                continue
            from NativeImportCache import describe

            entry = describe(data, history, saved[2])
            if not entry.get("fields"):
                continue
            info["editable"]["inline/" + key] = dict(entry, embedded=key)
        except (
            ValueError,
            KeyError,
            RuntimeError,
            ImportError,
            IndexError,
            OverflowError,
            struct.error,
            zlib.error,
        ):
            continue


def original(raw, key):
    block = fr.embedded_parts(raw).get(key)
    check(block, "原装配找不到唯一的内嵌零件。")
    return nd.unpack(block, 32 * 1024**2)


def source_data(raw, key):
    from AssemblyReader import DisplayLists

    check(key.endswith(".sldprt") and Path(key).name == key and "\\" not in key and key == key.casefold())
    piece = original(raw, key)
    display = DisplayLists(read_blocks(raw), None)
    check(display.block and display.block.expanded <= 256 * 1024**2)
    source = section(display, key)
    check(source, "找不到内嵌件的显示记录。")
    return piece, source[2]


def bounds_record(xml, root, key, old, new):
    files = nd.tree_files(root)
    matched = [m for m in root.findall("./{*}swModelList/{*}swModel") if files.get(m.get("swFileRef")) == key]
    check(len(matched) == 1 and matched[0].get("swConfigurationId") == "0", "内嵌件的配置不唯一。")
    model = matched[0]
    old_values = tuple(map(float, model.get("swBoundingBox", "").split()))
    check(len(old_values) == 6 and nd.similar(old_values, old[6:9] + old[3:6]), "内嵌件的原始装配边界不符。")
    replacement = " ".join(format(v, ".17g") for v in new[6:9] + new[3:6])
    model.set("swBoundingBox", replacement)
    marker = re.compile(rb'\bid="' + re.escape(model.get("id").encode()) + rb'"')

    def update(match):
        row = match[0]
        if not marker.search(row):
            return row
        return re.sub(rb'swBoundingBox="[^"]*"', b'swBoundingBox="' + replacement.encode() + b'"', row)

    changed = re.sub(rb"<swModel\s[^>]*>", update, xml)
    check(nd.ET.tostring(nd.ET.fromstring(changed)) == nd.ET.tostring(root))
    return changed


def update(raw, key, prior, replacement, before, after):
    from AssemblyReader import DisplayLists

    blocks = read_blocks(raw)
    embedded = fr.embedded_parts(raw)
    node = nd.ET.fromstring(nd.tree_bytes(blocks))
    referenced = key in nd.tree_files(node).values()
    if key not in embedded and not referenced:
        return raw
    edits = {}
    if key in embedded:
        check(nd.unpack(embedded[key], 32 * 1024**2) == prior, "另一个装配保存了同名但内容不同的内嵌件。")
        edits[embedded[key].name] = replacement
    if referenced:
        if not nd.similar(before.envelope, after.envelope):
            edits[nd.TREE] = bounds_record(nd.tree_bytes(blocks), node, key, before.envelope, after.envelope)
        display = DisplayLists(blocks, None)
        check(display.block and display.block.expanded <= 256 * 1024**2)
        saved = section(display, key)
        check(saved and zlib.crc32(display.data) == display.block.crc, "内嵌件的显示记录不能核对。")
        a, b, local = saved
        pixels = bytearray(display.data)
        pixels[a:b] = imported.reshape(local, before, after)
        check(len(pixels) == len(display.data))
        edits[nd.DISPLAY] = pixels
        del display
    result = NativeStreams.pack(raw, edits)
    if key in embedded:
        check(original(result, key) == replacement)
    return result


def save(source, target, job):
    """Never extract a virtual part to an untrusted host path."""
    import NativeMateGraph as graph

    source = source.absolute()
    target = target.absolute()
    check(source.is_file() and not source.is_symlink() and source.suffix.casefold() == ".sldasm")
    check(target.parent.is_dir() and not os.path.lexists(target), "目标已存在，请另选新文件夹。")
    raw = source.read_bytes()
    key = job["component"]
    check(nd.digest(raw) == job["sourceSHA"], "原装配已经变化。")
    piece, mesh = source_data(raw, key)
    check(nd.digest(piece) == job["partSHA"], "内嵌零件已经变化。")
    if job.get("detach") is True:
        check(target.suffix.casefold() == ".sldprt", "请选择 SLDPRT 文件。")
        fields = job.get("fields", {})
        check(
            isinstance(fields, dict)
            and all(type(v) in (int, float) and 0.001 <= v < 1000 for v in fields.values())
        )
        detached = imported.change(piece, fields, mesh)[2] if fields else piece
        with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
            test = Path(tmp) / target.name
            test.write_bytes(detached)
            check(test.read_bytes() == detached)
            from AssemblyReader import inspect

            inspect(test, Path(tmp) / "read", None)
            check(nd.digest(source.read_bytes()) == job["sourceSHA"])
            if ctypes.CDLL(None, use_errno=True).renamex_np(os.fsencode(test), os.fsencode(target), 4) != 0:
                raise OSError(ctypes.get_errno(), "保存内嵌件失败。")
        return dict(files=1, sha=nd.digest(detached), solved=[], updated=[], embedded=key)
    paths = nd.project_files(source, raw)
    check(not any(p.name.casefold() == key for p in paths), "同目录有同名外部零件，无法区分来源。")
    signatures = {p: nd.digest(p.read_bytes()) for p in paths}
    fields = job["fields"]
    check(
        isinstance(fields, dict)
        and fields
        and all(type(v) in (int, float) and 0.001 <= v < 1000 for v in fields.values())
    )
    before, after, result = imported.change(piece, fields, mesh)
    check(nd.digest(piece) != nd.digest(result))
    updated = []
    groups = graph.read_set(paths)
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        folder = Path(tmp) / "project"
        folder.mkdir()
        for p in paths:
            data = p.read_bytes()
            if p.suffix.casefold() == ".sldasm":
                output = update(data, key, piece, result, before, after)
                if output != data:
                    updated.append(p.name)
            else:
                output = data
            file = folder / p.name
            file.write_bytes(output)
            check(nd.digest(file.read_bytes()) == nd.digest(output))
        check(source.name in updated)
        back, shown = source_data((folder / source.name).read_bytes(), key)
        check(back == result and shown == imported.reshape(mesh, before, after))
        check(all(nd.digest(p.read_bytes()) == d for p, d in signatures.items()), "写入过程中原件已改变。")
        if ctypes.CDLL(None, use_errno=True).renamex_np(os.fsencode(folder), os.fsencode(target), 4) != 0:
            raise OSError(ctypes.get_errno(), "无法新建装配文件夹。")
    return dict(
        files=len(paths),
        sha=nd.digest(result),
        solved=[],
        updated=updated,
        embedded=key,
        mateInfo=graph.digest_report(groups),
        mirrored=[],
    )
