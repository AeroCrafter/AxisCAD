"""Recover editable features from an imported B-rep and write analytic geometry.

The imported feature remains intact. Inferred dimensions are reconstructed on
read and never masquerade as original sketch IDs.
"""

import math
import struct
from dataclasses import dataclass, replace

import NativeBores as bores
import NativeBodyEdit as edit
from NativeDepth import (
    CONFIG,
    DISPLAY,
    LW,
    bounds,
    check,
    digest,
    doubles,
    iter_tables,
    near,
    put,
    rewrite,
    similar,
)
from NativeGeometry import parse
from NativeRadial import circle_offset
from NativeRecognition import LOCAL


@dataclass
class SplitBody(bores.Perforated):
    span: tuple = ()
    axes: tuple = ()


@dataclass
class Bore:
    key: str
    center: tuple
    axis: int
    ends: tuple
    radius: float
    radii: tuple
    markers: tuple
    body: int = 0
    caps: tuple = ()


def read(raw, display=None):
    return edit.payload(raw, display)


def scan_face(wall, lookup, xt):
    d = wall.values
    r = d["radius"]
    face = lookup[d["owner"]].values
    check(face["sense"] != d["sense"] and 0.00005 < r < 0.5)
    center = d["pvec"]
    axis = next(i for i, v in enumerate(d["axis"]) if near(abs(v), 1))
    uv = [i for i in range(3) if i != axis]
    loop = lookup[face["loop"]].values
    check(loop["next"] == 0)
    first = loop["halfedge"]
    h = first
    walls = set()
    lines = set()
    radii = {circle_offset(xt, wall)}
    points = set()
    ends = []
    for _ in range(4):
        step = lookup[h].values
        curve = lookup[lookup[step["edge"]].values["curve"]]
        adj = lookup[lookup[lookup[step["other"]].values["loop"]].values["face"]]
        other = lookup[adj.values["surface"]]
        points.add(lookup[step["vertex"]].values["point"])
        if curve.name == "LINE":
            check(other.name == "CYLINDER" and near(abs(curve.values["direction"][axis]), 1))
            walls.add(other.index)
            lines.add(curve.index)
        else:
            check(
                curve.name == "CIRCLE"
                and other.name == "PLANE"
                and near(abs(other.values["normal"][axis]), 1)
            )
            c = curve.values["centre"]
            check(all(near(c[i], center[i]) for i in uv) and near(curve.values["radius"], r))
            ends.append(c[axis])
            radii.add(circle_offset(xt, curve))
        h = step["forward"]
    check(
        h == first
        and len(walls) == 1
        and len(points) == 4
        and len(lines) == len(ends) == 2
        and len(radii) == 3
    )
    check(max(ends) - min(ends) > 1e-6)
    markers = set()
    for obj in lines | points:
        q = lookup[obj]
        value = q.values["pvec"]
        check(near(math.hypot(*(value[i] - center[i] for i in uv)), r))
        marker = xt.find(struct.pack(">3d", *value), q.start, q.end)
        check(marker >= q.start)
        markers.add(marker)
    return walls.pop(), axis, tuple(center), tuple(sorted(ends)), r, radii, markers


def sectors(data, profile, cache=None):
    result = []
    r = profile.radius
    c = profile.center
    axis = profile.axis
    uv = [i for i in range(3) if i != axis]
    if cache is None:
        cache = [(t, doubles(data, t.end + 12, 10)) for t in iter_tables(data)]
    for t, box in cache:
        if not similar((box[axis + 6], box[axis + 3]), profile.ends):
            continue
        if all(
            c[j] - r - 1e-9 <= box[j + 6] <= c[j] + 1e-9 and c[j] - 1e-9 <= box[j + 3] <= c[j] + r + 1e-9
            for j in uv
        ) and near(max(abs(box[i + j] - c[j]) for i in (3, 6) for j in uv), r):
            result.append((t, box))
    check(len(result) == 2, "圆孔壁与显示记录不符。")
    for j in uv:
        check(
            near(min(q[6 + j] for _, q in result), c[j] - r)
            and near(max(q[3 + j] for _, q in result), c[j] + r)
        )
    return result


def blind_ends(wall, lookup, hole):
    # Determine the material side of each planar end, including counterbores.
    face = lookup[wall.values["owner"]].values
    start = lookup[face["loop"]].values["halfedge"]
    h = start
    result = []
    for _ in range(4):
        half = lookup[h].values
        edge = lookup[lookup[half["edge"]].values["curve"]]
        if edge.name == "CIRCLE":
            neighbour = lookup[half["other"]].values
            plane = lookup[lookup[neighbour["loop"]].values["face"]].values
            surface = lookup[plane["surface"]].values
            z = edge.values["centre"][hole.axis]
            direction = surface["normal"][hole.axis] * (1 if surface["sense"] == plane["sense"] else -1)
            if (direction > 0) == near(z, hole.ends[0]):
                result.append(z)
        h = half["forward"]
    return tuple(sorted(result))


def split_holes(xt, nodes, display, tables, index, multiple):
    if sum(q.name == "BODY" for q in nodes) != 1:
        return []
    lookup = {n.index: n for n in nodes}
    pairs = {}
    holes = []
    for wall in nodes:
        if wall.name != "CYLINDER":
            continue
        try:
            mate, axis, c, ends, r, rad, pts = scan_face(wall, lookup, xt)
            if mate not in pairs:
                pairs[wall.index] = (mate, axis, c, ends, r, rad, pts)
                continue
            other, a, m, e, v, radii, markers = pairs[mate]
            check(
                other == wall.index
                and a == axis
                and near(v, r)
                and similar(e, ends)
                and pts == markers
                and all(near(c[i], m[i]) for i in range(3) if i != a)
            )
            hole = Bore(
                str(min(mate, wall.index)), c, axis, ends, r, tuple(sorted(rad | radii)), tuple(sorted(pts))
            )
            if multiple:
                hole.key = f"{index + 1}.{hole.key}"
            hole.body = index
            hole.caps = blind_ends(wall, lookup, hole)
            check(len(hole.caps) <= 1)
            if tables:
                sectors(display, hole, tables)
            holes.append(hole)
        except (ValueError, KeyError, IndexError, struct.error, StopIteration):
            continue
    return holes


def recognize(raw, display=None):
    s = read(raw, display)
    data = s[LOCAL]
    records = edit.local_bodies(data)
    tables = [(t, doubles(s[DISPLAY], t.end + 12, 10)) for t in iter_tables(s[DISPLAY])]
    check(tables or (display is None and len(s[DISPLAY]) < 16384))
    holes = []
    for index, (begin, end, xt) in enumerate(records):
        nodes = parse(xt)
        candidates = split_holes(xt, nodes, s[DISPLAY], tables, index, len(records) > 1)
        if candidates and len(records) > 1:
            try:
                edit.solid(data[begin:end])
            except (ValueError, RuntimeError, IndexError, KeyError):
                continue
        holes.extend(candidates)
    check(0 < len(holes) <= 256, "无可直接修改的双半圆柱孔壁。")
    return SplitBody(
        [],
        doubles(s[LW], 4, 10),
        bores.signature([b for t, b in tables]),
        span=tuple((a, b) for a, b, _ in records),
        axes=tuple(holes),
    )


def annotate(raw, history, display=None):
    import NativeBoss
    import NativeExtruded
    import NativeStation

    # Probe short, isolated pin partitions first on large components. This
    # avoids parsing many MiB of unrelated splines just to find a driver.
    readers = [recognize, NativeExtruded, NativeBoss, NativeStation]
    if len(raw) > 4 * 1024**2:
        readers = [NativeBoss, recognize, NativeExtruded, NativeStation]
    for reader in readers:
        try:
            if reader is recognize:
                shape = recognize(raw, display)
                break
            candidate = reader.recognize(raw, display)
        except ValueError:
            continue
        return reader.label(candidate, history, raw)
    else:
        raise ValueError("尚未定位到可独立修改的实体特征。")
    controls = []
    dims = []
    for i, h in enumerate(shape.axes, 1):
        name = "Ø" + str(i)
        center = "，".join(
            f"{'XYZ'[j]} {0.0 if abs(x) < 1e-10 else x * 1000:.5g}"
            for j, x in enumerate(h.center)
            if j != h.axis
        )
        controls.append(
            {
                "coordinates": (f"实体 {h.body + 1} · " if len(shape.span) > 1 else "") + center + " mm",
                "key": "I" + h.key,
                "feature": "recognized",
                "name": name,
                "title": "盲孔直径" if h.caps else "通孔直径",
                "mm": round(h.radius * 2000, 8),
            }
        )
        dims.append({"name": name, "unit": "m", "value": 2 * h.radius})
    history.append(
        {
            "number": "recognized",
            "type": "RecognizedHoles",
            "name": "识别特征 · 圆孔" if any(h.caps for h in shape.axes) else "识别特征 · 通孔",
            "config": history[0]["config"],
            "state": "active",
            "dimensions": dims,
        }
    )
    return {"fields": controls, "mm": 0, "sha": digest(raw)}


def reshape(data, before, after):
    if not isinstance(before, SplitBody):
        import NativeBoss

        if isinstance(before, NativeBoss.Feature):
            return NativeBoss.reshape(data, before, after)
        import NativeStation

        if isinstance(before, NativeStation.Feature):
            return NativeStation.reshape(data, before, after)
        import NativeExtruded

        return NativeExtruded.reshape(data, before, after)
    from NativeParameters import no_inversions

    out = bytearray(data)
    for old, new in zip(before.axes, after.axes, strict=True):
        if near(old.radius, new.radius):
            continue
        uv = [i for i in range(3) if i != old.axis]
        center = old.center

        def moved(pt):
            q = list(pt)
            for i in uv:
                q[i] = center[i] + (pt[i] - center[i]) * new.radius / old.radius
            return q

        points = set()
        for t, box in sectors(data, old):
            lo = moved(box[6:9])
            hi = moved(box[3:6])
            put(out, t.end + 12, *bounds(lo, hi))
            if t.end + 288 <= len(data) and near(doubles(data, t.end + 280, 1)[0], old.radius):
                put(out, t.end + 280, new.radius)
            first, count = t.descriptors[1]
            normals, n = t.descriptors[2]
            check(n == count and n > 0)
            for i in range(n):
                pt = struct.unpack_from("<3f", data, first + 12 * i)
                normal = struct.unpack_from("<3f", data, normals + 12 * i)
                check(
                    -1.001 * old.radius
                    < sum((pt[j] - center[j]) * normal[j] for j in uv)
                    < -0.94 * old.radius
                )
                points.add(pt)
        check(points)
        for t in iter_tables(data):
            box = doubles(data, t.end + 12, 10)
            if any(near(box[old.axis + 6], z) and near(box[old.axis + 3], z) for z in old.caps) and all(
                near(box[j + 3], center[j] + old.radius) and near(box[j + 6], center[j] - old.radius)
                for j in uv
            ):
                put(out, t.end + 12, *bounds(moved(box[6:9]), moved(box[3:6])))
            first, count = t.descriptors[1]
            for pos in range(first, first + 12 * count, 12):
                pt = struct.unpack_from("<3f", data, pos)
                if pt in points or (
                    min(abs(z - pt[old.axis]) for z in old.ends) < 1e-7
                    and abs(math.hypot(*(pt[j] - center[j] for j in uv)) - old.radius) < 1e-7
                ):
                    struct.pack_into("<3f", out, pos, *moved(pt))
    no_inversions(data, bytes(out))
    return bytes(out)


def change(raw, fields, display=None):
    if fields and all(k.startswith("IS") for k in fields):
        import NativeStation

        return NativeStation.change(raw, fields, display)
    if fields and all(k.startswith("IB") for k in fields):
        import NativeBoss

        return NativeBoss.change(raw, fields, display)
    if fields and all(k.startswith("IP") for k in fields):
        import NativeExtruded

        return NativeExtruded.change(raw, fields, display)
    s = read(raw, display)
    before = recognize(raw, display)
    check(set(fields) <= {"I" + p.key for p in before.axes})
    after = replace(
        before,
        axes=tuple(
            replace(p, radius=fields["I" + p.key] / 2000) if "I" + p.key in fields else p for p in before.axes
        ),
    )
    records = edit.local_bodies(s[LOCAL])
    changes = []
    parts = {}
    ids = {a.body for a, b in zip(before.axes, after.axes, strict=True) if not near(a.radius, b.radius)}
    check(ids, "请先修改直径。")
    for index in ids:
        start, end, transmit = records[index]
        item = s[LOCAL][start:end]
        xt = bytearray(transmit)
        pairs = [(a, b) for a, b in zip(before.axes, after.axes, strict=True) if a.body == index]
        volume, area = apply(xt, pairs)
        updated = edit.encode(item, xt)
        changes.append(edit.compare(item, updated, volume, area))
        parts[index] = updated
    saved = edit.replace_local(s[LOCAL], records, parts)
    edits = {LOCAL: saved, CONFIG: edit.mass_delta(s[CONFIG], changes)}
    pixels = reshape(s[DISPLAY], before, after) if before.face_boxes else s[DISPLAY]
    if display is None:
        edits[DISPLAY] = pixels
    result = rewrite(raw, edits)
    back = recognize(result, pixels if display is not None else None)
    check(
        len(back.axes) == len(after.axes)
        and all(
            a.key == b.key and near(a.radius, b.radius) and similar(a.center, b.center)
            for a, b in zip(after.axes, back.axes, strict=True)
        ),
        "重开时通孔位置或尺寸发生变化。",
    )
    return before, after, result


def apply(xt, pairs):
    delta = area = 0
    for a, b in pairs:
        if near(a.radius, b.radius):
            continue
        check(0.00001 < b.radius < 0.5)
        for pos in a.radii:
            check(near(doubles(xt, pos, 1, ">")[0], a.radius))
            put(xt, pos, b.radius, endian=">")
        for pos in a.markers:
            old = doubles(xt, pos, 3, ">")
            vals = [
                x if i == a.axis else a.center[i] + (x - a.center[i]) * b.radius / a.radius
                for i, x in enumerate(old)
            ]
            put(xt, pos, *vals, endian=">")
        length = a.ends[1] - a.ends[0]
        delta += math.pi * (a.radius * a.radius - b.radius * b.radius) * length
        area += 2 * math.pi * (b.radius - a.radius) * (length - (1 - len(a.caps)) * (a.radius + b.radius))
    return delta, area
