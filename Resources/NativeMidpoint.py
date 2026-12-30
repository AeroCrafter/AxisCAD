"""Keep two cross-drilled holes on the midpoints of their sketch diagonals."""

import math
import struct
from dataclasses import dataclass

import NativeBores as bores
import NativeDepth as nd
import NativeExtruded as prism
from NativeDepth import near, similar, doubles, put, check
from SWProfile import walk_numbers


@dataclass
class Mid:
    feature: str
    axis: int
    radius: float
    side: int
    half: float


def references(nodes, history, source, op):
    # Require the original point-to-midpoint constraints in both support
    # sketches and the three equal-radius orthogonal cylindrical surfaces.
    walls = [q.values for q in nodes if q.name == "CYLINDER"]
    ellipses = [q.values for q in nodes if q.name == "ELLIPSE"]
    if not ellipses:
        return ()
    check(len(walls) == 3 and len(ellipses) == 12 and op.axis == 2 and len(op.ends) == 1)
    check(near(op.ends[0].coord, op.value) and op.ends[0].direction == 1)
    check({next(j for j, v in enumerate(d["axis"]) if near(abs(v), 1)) for d in walls} == {0, 1, 2})
    r = walls[0]["radius"]
    check(all(near(w["radius"], r) for w in walls) and op.value > 2 * r)
    check(all(similar(q["centre"], (0, 0, op.value / 2)) for q in ellipses))
    records = []
    for sk in history:
        if not sk.get("curves") or sk["number"] == op.support:
            continue
        check(sk["number"] in source.midpoints and sk.get("plane") and sk["state"] == "active")
        check(sk["curves"] == 2 and len(sk.get("circles", [])) == 1)
        origin, u, v = sk["plane"]
        side = next(i for i in (0, 1) if abs(origin[i]) > r)
        j = next(i for i, axis in enumerate((u, v)) if near(axis[2], -1))
        owner = source.owner(sk["number"])
        check(source.extrusions.get(owner) == "through all")
        i, x, y, size = sk["circles"][0]
        check(i == 1 and near((x, y)[j], -op.value / 2) and near((x, y)[1 - j], 0) and near(size, r))
        records.append(Mid(sk["number"], j, size, side, abs(origin[side])))
    check(
        len(records) == 2 and {a.side for a in records} == {0, 1} and near(records[0].half, records[1].half)
    )
    return tuple(records)


def sketches(f, history, op, delta):
    out = bytearray(f)
    h = op.value
    for mark in op.midpoint:
        idx = next(i for i, q in enumerate(history) if q["number"] == mark.feature)
        sk = history[idx]
        start = bores.feature_start(f, sk)
        stop = bores.feature_start(f, history[idx + 1])
        check(0 < stop - start < 20000)
        axis = mark.axis
        # Two point records and a reference copy store the same
        # diagonal endpoint; the two 3D anchors store its model height.
        hosts = [
            p
            for p in walk_numbers(f, h)
            if start < p < stop and all(near(abs(q), mark.half) for q in doubles(f, p - 16, 2))
        ]
        ends = [
            p
            for p in walk_numbers(f, -h)
            if start < p < stop and near(abs(doubles(f, p + (8 if axis == 0 else -8), 1)[0]), mark.half)
        ]
        check(len(ends) == 3 and len(hosts) == 2)
        for pos in hosts:
            put(out, pos, h + delta)
        for pos in ends:
            put(out, pos, -h - delta)
        i, x, y, r = sk["circles"][0]
        center = (x, y)
        hits = []
        handles = []
        for pos in range(start, stop - 16):
            pt = doubles(f, pos, 2)
            if not all(math.isfinite(v) for v in pt):
                continue
            if f[pos - 2 : pos] == b"\x1e\0" and similar(pt, center):
                hits.append(pos)
            if near(math.dist(center, pt), r):
                handles.append(pos)
        check(len(hits) == 1 and len(handles) == 5 and f[handles[0] - 2 : handles[0]] == b"\x1e\0")
        for pos in hits + handles:
            at = pos + 8 * axis
            put(out, at, doubles(f, at, 1)[0] - delta / 2)
        uv = list(center)
        uv[axis] -= delta / 2
        sk["circles"] = [(i, *uv, r)]
    return out


def relocate(x, lookup, op, delta):
    count = 0
    for q in lookup.values():
        kind = q.name
        if kind not in ("CYLINDER", "ELLIPSE", "CIRCLE", "POINT"):
            continue
        d = q.values
        pt = d["centre" if kind in ("ELLIPSE", "CIRCLE") else "pvec"]
        if kind == "POINT":
            if near(pt[2], 0) or near(pt[2], op.value):
                continue
            check(abs(pt[2] - op.value / 2) <= op.midpoint[0].radius + 1e-9)
        elif kind == "CYLINDER":
            if near(abs(d["axis"][2]), 1.0):
                continue
            check(near(pt[2], op.value / 2))
        elif kind == "CIRCLE":
            if near(abs(d["normal"][2]), 1.0):
                continue
            check(near(pt[2], op.value / 2))
        v = tuple(pt[:2]) + (pt[2] + delta / 2,)
        prism.write_node(x, q, {"POINT": 24, "CYLINDER": 80, "CIRCLE": 80, "ELLIPSE": 88}[kind], pt, v)
        count += 1
    check(count == 26, "交叉孔的中点与相贯线数量不符。")


def cached_height(boxes, op):
    check(len(boxes) == 12)
    box = prism.range_box([q for t, q in boxes])
    h = box[5]
    side = op.midpoint[0].half
    r = op.midpoint[0].radius
    check(
        h > 2 * r
        and near(box[8], 0)
        and similar(box[3:5], (side, side))
        and similar(box[6:8], (-side, -side))
    )
    count = sum(near(b[5], h / 2 + r) and near(b[8], h / 2 - r) for t, b in boxes)
    check(count == 4 and sum(near(b[5], h) and near(b[8], h) for t, b in boxes) == 1)
    return h


def drivers(op, history):
    result = []
    for number in [op.support, *(q.feature for q in op.midpoint)]:
        sk = next(q for q in history if q["number"] == number)
        check(len(sk.get("circles", [])) == 1)
        i, x, y, r = sk["circles"][0]
        dim = next(
            d
            for d in sk["dimensions"]
            if d.get("role") == "driving"
            and d.get("kind") == "diameter"
            and d.get("reference") == "curve " + str(i)
        )
        check(near(dim["value"], r * 2) and near(r, op.midpoint[0].radius))
        result.append((sk, dim))
    return result


def control(op, history):
    rows = drivers(op, history)
    q, d = rows[0]
    item = bores.field("EX" + q["number"] + d["name"], q, d["name"], "三向孔径", d["value"] * 1000)
    item["linked"] = [dict(feature=r["number"], name=v["name"]) for r, v in rows[1:]]
    return item


def radii(x, height, r, new):
    import NativeGeometry
    from NativeRadial import circle_offset

    out = bytearray(x)
    n = 0
    factor = new / r
    for q in NativeGeometry.parse(x):
        d = q.values
        if q.name in ("CYLINDER", "CIRCLE"):
            check(near(d["radius"], r))
            put(out, circle_offset(x, q), new, endian=">")
            n += 1
        elif q.name == "ELLIPSE":
            pair = (d["major_radius"], d["minor_radius"])
            check(similar(pair, (math.sqrt(2) * r, r)))
            prism.write_node(out, q, 16, pair, [v * factor for v in pair])
            n += 1
        elif q.name == "POINT":
            pt = d["pvec"]
            if near(pt[2], height) or near(pt[2], 0):
                continue
            rel = [pt[0], pt[1], pt[2] - height / 2]
            check(all(near(abs(a), r / math.sqrt(2)) for a in rel))
            rel = [a * factor for a in rel]
            rel[2] += height / 2
            prism.write_node(out, q, 24, pt, rel)
            n += 1
    check(n == 29)
    return out


def resize_mesh(mesh, height, half, r, new):
    """Resize the circular rims and the shared elliptic intersections."""
    from NativeParameters import no_inversions

    result = bytearray(mesh)
    tables = prism.table_boxes(mesh)
    middle = (0.0, 0.0, height / 2)
    limit = (half, half, height / 2)
    factor = new / r
    coordinates = {}
    walls = 0
    for t, b in tables:
        candidates = [
            j
            for j in range(3)
            if all(
                abs(b[3 + i] - middle[i] - r) < 2e-8 and abs(b[6 + i] - middle[i] + r) < 2e-8
                for i in range(3)
                if j != i
            )
        ]
        if not candidates:
            continue
        check(len(candidates) == 1)
        walls += 1
        axis = candidates[0]
        uv = [i for i in range(3) if i != axis]
        first, count = t.descriptors[1]
        for pos in range(first, first + 12 * count, 12):
            point = struct.unpack_from("<3f", mesh, pos)
            local = [a - b for a, b in zip(point, middle)]
            check(0.97 * r < math.hypot(*(local[j] for j in uv)) < 1.001 * r)
            z = abs(local[axis])
            edge = max(abs(local[j]) for j in uv)
            check(edge - 1.0e-5 < z < limit[axis] + 1e-7)
            newpoint = [a * factor for a in local]
            if z > edge + 1e-7:
                fraction = (z - edge) / (limit[axis] - edge)
                moved = (
                    limit[axis]
                    if abs(z - limit[axis]) < 1e-7
                    else edge * factor + fraction * (limit[axis] - edge * factor)
                )
                newpoint[axis] = math.copysign(moved, local[axis])
            moved = tuple(a + b for a, b in zip(newpoint, middle))
            if point in coordinates:
                check(math.dist(moved, coordinates[point]) < 1.0e-7)
            coordinates[point] = moved
        lo = list(b[6:9])
        hi = list(b[3:6])
        for j in uv:
            lo[j], hi[j] = middle[j] - new, middle[j] + new
        for limits in (lo, hi):
            v = limits[axis] - middle[axis]
            if abs(v) < limit[axis] - 1.0e-7:
                limits[axis] = middle[axis] + v * factor
        put(result, t.end + 12, *nd.bounds(lo, hi))
        if near(doubles(mesh, t.end + 280, 1)[0], r):
            put(result, t.end + 280, new)
    check(walls == 6)
    for t, b in tables:
        first, count = t.descriptors[1]
        for pos in range(first, first + count * 12, 12):
            pt = struct.unpack_from("<3f", mesh, pos)
            if pt in coordinates:
                struct.pack_into("<3f", result, pos, *coordinates[pt])
    no_inversions(mesh, bytes(result))
    return bytes(result)


def section(half, height, r):
    # Volume of the union of three perpendicular through cylinders and
    # its internal wall area, accounting for their triple intersection.
    length = 4 * half + height
    removed = math.pi * length * r * r - 8 * math.sqrt(2) * r**3
    area = math.tau * length * r - (24 * math.sqrt(2) + 6 * math.pi) * r * r
    return -removed, area


def edit(raw, s, op, new, history):
    import NativeGeometry
    import NativeBodyEdit
    import NativeEndFace
    from NativeDimensions import circle_point, expect

    h = op.value
    half = op.midpoint[0].half
    r = op.midpoint[0].radius
    check(1.0e-5 < new < min(half, h / 2) * 0.95 and not near(r, new), "三孔直径不能超出块体。")
    f = bytearray(s[nd.FEATURES])
    for sk, dim in drivers(op, history):
        following = history[history.index(sk) + 1]
        start = bores.feature_start(f, sk)
        stop = bores.feature_start(f, following)
        original, at = bores.driver(f, start, stop, dim)
        circle, x, y, _ = sk["circles"][0]
        hit = [k for k in range(start, original - 15) if near(math.dist(doubles(f, k, 2), (x, y)), r)]
        check(len(hit) == 1)
        circle_point(f, hit[0], x, y, r, x, y, new)
        expect(f, (original, at, at + 258), 2 * r, 2 * new)
        for pos in [at + i for i in (234, 300, 316, 322, 338)]:
            if near(doubles(f, pos, 1)[0], 2 * r):
                put(f, pos, 2 * new)
        for pos in range(at + 16, at + 112, 8):
            value = doubles(f, pos, 1)[0]
            for center in (x, y):
                if near(abs(value - center), r):
                    put(f, pos, center + math.copysign(new, value - center))
                    break
        dim["value"] = new * 2
        sk["circles"] = [(circle, x, y, new)]
    item = s[nd.BODY]
    xt = NativeGeometry.transmit(item, 0)
    block = NativeBodyEdit.encode(item, radii(xt, h, r, new))
    volume, area = section(half, h, r)
    v2, a2 = section(half, h, new)
    masses = NativeBodyEdit.compare(item, block, v2 - volume, a2 - area, precise=True)
    display = s[nd.DISPLAY]
    stored = cached_height(prism.table_boxes(display), op)
    env = doubles(s[nd.LW], 4, 10)
    if not near(stored, h):
        old = doubles(display, 8, 10)
        check(near(old[5], stored))
        display = NativeEndFace.redraw(display, op, 0.0)
        display = display.replace(struct.pack("<10d", *old), struct.pack("<10d", *env))
    display = resize_mesh(display, h, half, r, new)
    data = nd.rewrite(
        raw,
        {
            nd.BODY: block,
            nd.FEATURES: f,
            nd.DISPLAY: display,
            nd.CONFIG: NativeBodyEdit.mass_delta(s[nd.CONFIG], [masses]),
        },
    )
    return data
