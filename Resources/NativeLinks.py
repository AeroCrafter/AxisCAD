"""Provenance of native features and rebuilding linked, mirrored bore geometry."""

import math
import re
import struct
from dataclasses import replace
from xml.etree import ElementTree as ET

import NativeDepth as nd
from NativeDepth import (
    BODY,
    CONFIG,
    DISPLAY,
    FEATURES,
    LW,
    check,
    doubles,
    put,
    similar,
)
from sldprt.blocks import find_block, read_blocks

STOCK = CONFIG + "-StockBodies"
FEATURE_XML = "swXmlContents/Features"
TYPES = {
    "moMBimport_c": "导入实体",
    "moBaseBody_c": "基础实体",
    "moMirrorStock_c": "镜像派生件",
    "moSavedExtBody_c": "外部派生件",
}


def declarations(data):
    names = set()
    for mark in re.finditer(rb"\xff\xff\x01\x00", data):
        pos = mark.end()
        size = int.from_bytes(data[pos : pos + 2], "little")
        token = data[pos + 2 : pos + 2 + size]
        if 2 < size <= 100 and len(token) == size and re.fullmatch(rb"[a-zA-Z0-9_]+", token):
            names.add(token.decode("ascii"))
    return names


def feature_xml(raw):
    return ET.fromstring(nd.unpack(find_block(read_blocks(raw), FEATURE_XML), 4 * 1024**2))


def local_file(tree):
    model = tree.find("./{*}swModelList/{*}swModel")
    if model is None:
        return None
    return next(
        (r for r in tree.findall("./{*}swHeader/{*}swFile") if r.get("id") == model.get("swFileRef")), None
    )


def source_ref(tree, mirror=False):
    """Resolution uses model IDs. A Windows path in the file never becomes a host path."""
    models = {m.get("id"): m for m in tree.findall("./{*}swModelList/{*}swModel")}
    files = {f.get("id"): f for f in tree.findall("./{*}swHeader/{*}swFile")}
    names = nd.tree_files(tree)
    sources = []
    for ref in tree.findall("./{*}swExtFeatureList/{*}swExtFeature"):
        if ref.get("swSuppressed") != "0" or (mirror and ref.get("swFeatureType") != "MirrorStock"):
            continue
        model = models.get(ref.get("swModelRef"))
        if model is None:
            continue
        key = model.get("swFileRef")
        name = names.get(key, "")
        if name.endswith(".sldprt") and name not in (".sldprt", "..sldprt"):
            sources.append((name, files[key].get("swCreationTime")))
    return sources[0] if len(sources) == 1 else None


def evidence(raw, history, local):
    blocks = read_blocks(raw)
    features = [b for b in blocks if re.fullmatch(r"Contents/Config-\d+-ResolvedFeatures", b.name)]
    if not features:
        return None
    kinds = set()
    for f in features:
        kinds.update(declarations(nd.unpack(f, 16 * 1024**2)))
    found = [k for k in TYPES if k in kinds and any(h["type"] == k for h in history)]
    if len(found) != 1:
        return None
    tree = feature_xml(raw)
    profile = any(k in kinds for k in ("moProfileFeature_c", "mo3DProfileFeature_c", "moSketchRegion_c"))
    curves = any(k.startswith("sg") and k not in ("sgSketch", "sgPointHandle") for k in kinds)
    info = {"kind": TYPES[found[0]], "profiles": profile, "curves": curves, "streams": len(features)}
    if found[0] in ("moSavedExtBody_c", "moMirrorStock_c"):
        ref = source_ref(tree)
        if ref:
            key, stamp = ref
            info["source"] = key
            path = local.get(key)
            if (
                stamp
                and path
                and not path.is_symlink()
                and path.is_file()
                and path.stat().st_size <= 16 * 1024**2
            ):
                base = local_file(feature_xml(path.read_bytes()))
                if base is not None and base.get("swCreationTime") == stamp:
                    info["source"] = path.name
                    info["path"] = str(path)
    return info


def describe(source, files, records):
    local = {}
    for path in source.parent.iterdir():
        if path.suffix.casefold() == ".sldprt":
            key = path.name.casefold()
            local[key] = None if key in local else path
    result = {}
    for name, path in files.items():
        rows = records.get(name)
        if not rows or any(i.get("curves") for i in rows):
            continue
        try:
            if path.stat().st_size > 64 * 1024**2:
                continue
            data = evidence(path.read_bytes(), rows, local)
            if data:
                result[name] = data
        except (OSError, ValueError, KeyError, IndexError, struct.error, ET.ParseError):
            continue
    return result


def reflect_bores(data, old, new, axis):
    import NativeBores as bores
    from SWProfile import analytic

    xt, nodes, tag, rest = analytic(data, multiple=True)
    cuts = []
    seen = set()
    for src, dst in zip(old.cuts, new.cuts, strict=True):
        holes = []
        for h in src.holes:
            center = list(h.center)
            start, end = h.start, h.end
            if axis is not None:
                center[axis] *= -1
                if h.axis == axis:
                    start, end = -h.end, -h.start
            # A cylinder origin may be outside the trimmed portion.
            # Its centre line and both actual rims identify the mirrored cut.
            center[h.axis] = start
            offsets, ends = bores.wall_records(nodes, xt, h.axis, center, src.radius)
            check(
                similar(ends, (start, end)) and not seen.intersection(offsets), "镜像件的孔位与源件不匹配。"
            )
            seen.update(offsets)
            holes.append(replace(h, center=tuple(center), start=start, end=end, offsets=offsets))
            for pos in offsets:
                put(xt, pos, dst.radius, endian=">")
        cuts.append(replace(src, holes=holes))
    return nd.partition(xt, tag, rest), cuts


def rebuild_mirror(raw, old, new, result):
    import NativeBores as bores
    from NativeDimensions import geometry, solid

    check(isinstance(old, bores.Perforated), "源件包含尚不能联动的镜像特征，未写出。")
    streams = geometry(raw)
    stock = nd.unpack(find_block(read_blocks(raw), STOCK), 8 * 1024**2)
    box = doubles(streams[LW], 4, 10)
    axes = []
    for j in range(3):
        lo, hi = list(old.envelope[6:9]), list(old.envelope[3:6])
        hi[j], lo[j] = -lo[j], -hi[j]
        # Display extrema can omit a hidden body. The file still stores
        # its true extents in the six limits of the lightweight envelope.
        if similar(tuple(hi) + tuple(lo), box[3:9]):
            axes.append(j)
    check(len(axes) == 1, "镜像基准面不唯一。")
    import NativeEndFace

    if isinstance(old, NativeEndFace.Part):
        return NativeEndFace.linked(raw, old, new, result, axes[0], streams, stock)
    output, cuts = reflect_bores(streams[BODY], old, new, axes[0])
    base, _ = reflect_bores(stock, old, new, None)
    b0, _ = solid(streams[BODY], multiple=True)
    b1, props = solid(output, multiple=True)
    source, _ = solid(geometry(result)[BODY], multiple=True)
    saved, _ = solid(base, multiple=True)
    for body in (source, saved, b1):
        check(
            all(body[k] == b0[k] for k in ("edges", "faces"))
            and all(
                math.isclose(body[k], b1[k], rel_tol=1e-9, abs_tol=1e-5) for k in ("volume_mm3", "area_mm2")
            ),
            "镜像实体、源件与基体缓存未能同时通过校验。",
        )
    before = bores.Perforated(
        cuts,
        box,
        bores.signature(doubles(streams[DISPLAY], t.end + 12, 10) for t in nd.iter_tables(streams[DISPLAY])),
    )
    after = replace(before, cuts=[replace(c, radius=d.radius) for c, d in zip(cuts, new.cuts, strict=True)])
    changes = {
        BODY: output,
        STOCK: base,
        CONFIG: bores.mass_cache(streams[CONFIG], b0, b1, props),
        DISPLAY: bores.reshape(streams[DISPLAY], before, after),
    }
    updated = nd.rewrite(raw, changes)
    check(geometry(updated)[FEATURES] == streams[FEATURES])
    return before, after, updated


def linked_parts(paths, part, old, new, result):
    stamp = None
    links = {}
    for p in paths:
        if p == part or p.suffix.casefold() != ".sldprt":
            continue
        raw = p.read_bytes()
        blocks = read_blocks(raw)
        if not find_block(blocks, STOCK) or not find_block(blocks, FEATURE_XML):
            continue
        tree = feature_xml(raw)
        ref = source_ref(tree, mirror=True)
        if not ref or ref[0] != part.name.casefold():
            continue
        if stamp is None:
            original = local_file(feature_xml(part.read_bytes()))
            stamp = original.get("swCreationTime") if original is not None else None
        check(stamp and stamp == ref[1], "镜像件引用了同名的其他源文件。")
        links[p] = (*rebuild_mirror(raw, old, new, result), nd.digest(raw))
    return links
