"""Recognize paired half-cylinder through holes and edit an existing imported B-rep.

The imported feature remains intact. Inferred dimensions are reconstructed on
read and never masquerade as original sketch IDs.
"""

import math
import struct
from dataclasses import dataclass, replace

import NativeBores as bores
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
    partition,
    put,
    rewrite,
    similar,
    unpack,
)
from NativeDimensions import solid
from NativeGeometry import bodies, parse
from NativeRadial import circle_offset
from NativeRecognition import LOCAL
from sldprt.blocks import find_block, read_blocks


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


def read(raw):
    blocks = read_blocks(raw)
    return {name: unpack(find_block(blocks, name), 8 * 1024**2) for name in (LOCAL, DISPLAY, CONFIG, LW)}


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


def sectors(data, profile):
    result = []
    r = profile.radius
    c = profile.center
    axis = profile.axis
    uv = [i for i in range(3) if i != axis]
    for t in iter_tables(data):
        box = doubles(data, t.end + 12, 10)
        if not similar((box[axis + 6], box[axis + 3]), profile.ends):
            continue
        if all(c[j] - r - 1e-9 <= box[j + 6] <= box[j + 3] <= c[j] + r + 1e-9 for j in uv):
            result.append((t, box))
    check(len(result) == 2, "圆孔壁与显示记录不符。")
    for j in uv:
        check(
            near(min(q[6 + j] for _, q in result), c[j] - r)
            and near(max(q[3 + j] for _, q in result), c[j] + r)
        )
    return result


def recognize(raw):
    s = read(raw)
    data = s[LOCAL]
    records = list(bodies(data))
    check(len(records) == 1)
    start, end, xt = records[0]
    check(
        end + 4 == len(data)
        and start >= 14
        and struct.unpack_from("<I", data, start - 5)[0] == end - start + 5
    )
    nodes = parse(xt)
    check(sum(q.name == "BODY" for q in nodes) == 1)
    boxes = [doubles(s[DISPLAY], t.end + 12, 10) for t in iter_tables(s[DISPLAY])]
    check(len(boxes) == sum(n.name == "FACE" for n in nodes))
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
            sectors(s[DISPLAY], hole)
            holes.append(hole)
        except (ValueError, KeyError, IndexError, struct.error, StopIteration):
            continue
    check(0 < len(holes) <= 64)
    return SplitBody([], doubles(s[LW], 4, 10), bores.signature(boxes), span=(start, end), axes=tuple(holes))


def annotate(raw, history):
    shape = recognize(raw)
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
                "coordinates": center + " mm",
                "key": "I" + h.key,
                "feature": "recognized",
                "name": name,
                "title": "通孔直径",
                "mm": round(h.radius * 2000, 8),
            }
        )
        dims.append({"name": name, "unit": "m", "value": 2 * h.radius})
    history.append(
        {
            "number": "recognized",
            "type": "RecognizedHoles",
            "name": "识别特征 · 通孔",
            "config": history[0]["config"],
            "state": "active",
            "dimensions": dims,
        }
    )
    return {"fields": controls, "mm": 0, "sha": digest(raw)}


def reshape(data, before, after):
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


def change(raw, fields):
    s = read(raw)
    before = recognize(raw)
    check(set(fields) <= {"I" + p.key for p in before.axes})
    after = replace(
        before,
        axes=tuple(
            replace(p, radius=fields["I" + p.key] / 2000) if "I" + p.key in fields else p for p in before.axes
        ),
    )
    data = s[LOCAL]
    start, end = before.span
    source = data[start:end]
    xt, _, tag, rest = bores.analytic(source)
    delta = area = 0
    for a, b in zip(before.axes, after.axes, strict=True):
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
        area += 2 * math.pi * (b.radius - a.radius) * (length - a.radius - b.radius)
    check(any(not near(a.radius, b.radius) for a, b in zip(before.axes, after.axes)), "请先修改直径。")
    newbody = partition(xt, tag, rest)
    old, _ = solid(source)
    new, props = solid(newbody)
    check(
        new["edges"] == old["edges"]
        and new["faces"] == old["faces"]
        and abs(new["volume_mm3"] - old["volume_mm3"] - delta * 1e9) < 1e-4
        and abs(new["area_mm2"] - old["area_mm2"] - area * 1e6) < 1e-4,
        "改动影响相邻面，停止保存。",
    )
    saved = bytearray(data[:start]) + newbody + data[end:]
    struct.pack_into("<I", saved, start - 5, len(newbody) + 5)
    edits = {
        LOCAL: saved,
        DISPLAY: reshape(s[DISPLAY], before, after),
        CONFIG: bores.mass_cache(s[CONFIG], old, new, props),
    }
    result = rewrite(raw, edits)
    back = recognize(result)
    check(
        len(back.axes) == len(after.axes)
        and all(
            a.key == b.key and near(a.radius, b.radius) for a, b in zip(after.axes, back.axes, strict=True)
        ),
        "重开时通孔位置或尺寸发生变化。",
    )
    return before, after, result
