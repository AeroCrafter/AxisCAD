"""Change the length between two stations of a prismatic or turned feature.

A cut across the solid must be a single rectangular section or two matching
half cylinders. The geometry past that section is translated as a rigid set.
For a drafted four-sided foot the new end is intersected with the original
side lines so that all four draft angles remain unchanged.
"""

from dataclasses import dataclass, replace
import math
import struct

import NativeBodyEdit as body
import NativeBores as bores
import NativeDepth as nd
import NativeExtruded as prism
import NativeGeometry as ng
from NativeDepth import check, doubles, put, near, similar
from NativeRecognition import walk, LOCAL
from NativeSolve import add, UNIT
from SWMotion import dot, scale, vector


@dataclass
class Section:
    axis: int
    serial: int
    foot: bool
    low: float
    high: float
    moving: tuple
    points: tuple
    slopes: tuple
    surface: float
    perimeter: float

    @property
    def key(self):
        return f"IS{self.axis}.{self.serial}"

    @property
    def length(self):
        return self.high - self.low

    @property
    def kind(self):
        return "拔模底座" if self.foot else "直轴段" if self.surface > 0 else "直壁段"


@dataclass
class Feature(prism.SolidFeature):
    profile: Section = None


def topology(nodes):
    lookup = {q.index: q for q in nodes}
    vertices = {q.index: q.values["pvec"] for q in nodes if q.name == "POINT"}
    faces = {}
    edges = {}
    for q in nodes:
        if q.name != "FACE":
            continue
        d = q.values
        points = set()
        for loop in walk(lookup, d["loop"], "next"):
            for half in walk(lookup, loop["halfedge"], "forward"):
                first = lookup[half["vertex"]].values["point"]
                second = lookup[lookup[half["other"]].values["vertex"]].values["point"]
                points.update([first, second])
                curve = half["curve"] or lookup[half["edge"]].values["curve"]
                check(curve)
                edges.setdefault(curve, set()).update((first, second))
        check(points)
        faces.setdefault(d["surface"], set()).update(points)
    check(4 <= len(vertices) <= 5000 and len(faces) >= 4)
    return lookup, vertices, faces, edges


def draft(topo, j, low, high):
    nodes, vertices, faces, edges = topo
    base = {key for key, v in vertices.items() if near(v[j], low)}
    check(len(base) == 4 and high - low > 1e-5)
    shifts = {}
    move = []
    cap = False
    for key, ids in faces.items():
        if not base.intersection(ids):
            continue
        surf = nodes[key]
        check(surf.name == "PLANE")
        if ids == base:
            check(near(abs(surf.values["normal"][j]), 1.0))
            cap = True
            move.append(key)
    check(cap)
    for key, ids in edges.items():
        near_ids = base.intersection(ids)
        if not near_ids:
            continue
        line = nodes[key]
        check(line.name == "LINE" and len(ids) == 2)
        if near_ids == ids:
            move.append(key)
            continue
        i = next(iter(near_ids))
        direction = line.values["direction"]
        check(abs(direction[j]) > 0.2 and i not in shifts)
        shifts[i] = scale(direction, -1.0 / direction[j])
    check(shifts.keys() == base and any(math.hypot(*d) > 1.0001 for d in shifts.values()))
    oriented = [i for i in range(3) if i != j]
    for axis in oriented:
        values = {round(vertices[k][axis], 9) for k in base}
        check(len(values) == 2)
        for v in values:
            group = [shifts[k][axis] for k in base if abs(vertices[k][axis] - v) < 1e-8]
            check(len(group) == 2 and near(*group))
    return Section(j, 0, True, low, high, tuple(move), tuple(shifts), tuple(shifts.values()), 0.0, 0.0)


def section(topo, j, serial, low, high):
    lookup, vertices, faces, edges = topo
    right = {i for i, v in vertices.items() if v[j] > (low + high) / 2}
    moving = []
    crossing = []
    boundary = []
    for index, ids in faces.items():
        if not ids.intersection(right):
            continue
        if ids <= right:
            moving.append(index)
        else:
            surf = lookup[index]
            d = surf.values
            check(
                (surf.name == "PLANE" and near(d["normal"][j], 0))
                or (surf.name == "CYLINDER" and near(abs(d["axis"][j]), 1))
            )
            crossing.append(surf)
    for index, ids in edges.items():
        if not ids.intersection(right):
            continue
        item = lookup[index]
        if ids <= right:
            check(item.name in ("LINE", "CIRCLE", "B_CURVE"))
            moving.append(index)
        else:
            check(item.name == "LINE" and near(abs(item.values["direction"][j]), 1) and len(ids) == 2)
            boundary.append(item.values["pvec"])
    if len(crossing) == 2:
        check(len(boundary) == 2 and all(s.name == "CYLINDER" for s in crossing))
        a, b = (s.values for s in crossing)
        r = a["radius"]
        check(near(r, b["radius"]) and all(near(a["pvec"][k], b["pvec"][k]) for k in range(3) if k != j))
        check(all(lookup[d["owner"]].values["sense"] == d["sense"] for d in (a, b)))
        area = math.pi * r * r
        perimeter = math.tau * r
    else:
        check(len(crossing) == 4 and len(boundary) == 4 and all(s.name == "PLANE" for s in crossing))
        dims = []
        for k in range(3):
            if k == j:
                continue
            q = sorted(v[k] for v in boundary)
            check(near(q[0], q[1]) and near(q[2], q[3]) and q[2] - q[1] > 1e-5)
            dims.append(q[3] - q[0])
        area = -math.prod(dims)
        perimeter = 2 * sum(dims)
    check(all(lookup[i].name in ("LINE", "CIRCLE", "CYLINDER", "PLANE", "TORUS", "B_CURVE") for i in moving))
    return Section(j, serial, False, low, high, tuple(moving), tuple(right), (), area, perimeter)


def recognize(raw, display=None, desired=None):
    data = body.payload(raw, display)
    rec = body.local_bodies(data[LOCAL])
    check(len(rec) == 1)
    xt = rec[0][2]
    nodes = ng.parse(xt)
    topo = topology(nodes)
    candidates = []
    for axis in (2, 1, 0):
        levels = sorted(set(round(v[axis], 13) for v in topo[1].values()))
        if len(levels) > 120:
            continue
        for idx, (a, b) in enumerate(zip(levels, levels[1:])):
            if b - a < 0.00012:
                continue
            try:
                if idx == 0 and axis == 2:
                    option = draft(topo, axis, a, b)
                else:
                    option = section(topo, axis, idx, a, b)
                if not desired or option.key == desired:
                    candidates.append(option)
            except (ValueError, KeyError, IndexError, ZeroDivisionError):
                continue
    check(candidates, "没有可修改的直壁段或拔模底座。")
    # Prefer a truly cylindrical shank, then a drafted end or a straight extension.
    value = min(candidates, key=lambda k: (0 if k.surface > 0 else 1 if k.foot else 2, -k.axis, k.serial))
    boxes = [q for _, q in prism.table_boxes(data[nd.DISPLAY])]
    return Feature([], doubles(data[nd.LW], 4, 10), bores.signature(boxes), profile=value)


def label(shape, history, raw):
    s = shape.profile
    title = "底座厚度" if s.foot else "轴段长度" if s.surface > 0 else "直壁长度"
    history.append(
        dict(
            number="recovered",
            type="RecognizedStation",
            name="识别特征 · " + s.kind,
            config=history[0]["config"],
            state="active",
            dimensions=[dict(name="D1", unit="m", value=s.length)],
        )
    )
    return dict(
        fields=[dict(key=s.key, name="D1", feature="recovered", title=title, mm=round(s.length * 1e3, 8))],
        sha=nd.digest(raw),
        mm=0,
    )


def translate(x, s, delta):
    out = bytearray(x)
    lookup = {n.index: n for n in ng.parse(x)}
    move = scale(UNIT[s.axis], -delta if s.foot else delta)
    for ident in s.moving:
        item = lookup[ident]
        if item.name == "B_CURVE":
            curve = lookup[item.values["nurbs"]].values
            poles = lookup[curve["bspline_vertices"]]
            old = poles.values["vertices"]
            stride = curve["vertex_dim"]
            check(stride == 3 + int(curve["rational"]))
            new = list(old)
            for offset in range(0, len(old), stride):
                weight = old[offset + 3] if stride == 4 else 1
                new[offset + s.axis] += move[s.axis] * weight
            prism.write_node(out, poles, 8 * len(old), old, new)
            continue
        distance = {"PLANE": 72, "CYLINDER": 80, "CIRCLE": 80, "LINE": 48, "TORUS": 88}[item.name]
        point = item.values["centre" if item.name in ("CIRCLE", "TORUS") else "pvec"]
        prism.write_node(out, item, distance, point, add(point, move))
    pairs = []
    for idx, ident in enumerate(s.points):
        item = lookup[ident]
        old = item.values["pvec"]
        new = add(old, scale(s.slopes[idx], delta) if s.foot else move)
        prism.write_node(out, item, 24, old, new)
        pairs.append((tuple(old), new))
    if s.foot:
        # Intersect each original side with the displaced support plane.
        for ident in s.moving:
            item = lookup[ident]
            if item.name != "LINE":
                continue
            idx = next(
                i
                for i, (v, _) in enumerate(pairs)
                if math.hypot(
                    *vector(
                        vector(v, item.values["pvec"]),
                        scale(
                            item.values["direction"],
                            dot(vector(v, item.values["pvec"]), item.values["direction"]),
                        ),
                    )
                )
                < 1e-8
            )
            put(out, item.end - 48, *pairs[idx][1], endian=">")
    return out, tuple(pairs)


def reshape(data, before, after):
    from NativeParameters import no_inversions

    old = before.profile
    delta = after.profile.length - old.length
    j = old.axis
    half = (old.low + old.high) / 2
    buffer = bytearray(data)
    count = 0
    for t, box in prism.table_boxes(data):
        first, n = t.descriptors[1]
        p0 = []
        p1 = []
        for pos in range(first, first + 12 * n, 12):
            point = struct.unpack_from("<3f", data, pos)
            v = list(point)
            if old.foot:
                if point[j] < half:
                    matches = [b for a, b in after.shifted if math.dist(a, point) < 2e-7]
                    check(len(matches) == 1, "端面采样点无法匹配原棱。")
                    v = matches[0]
            elif point[j] > old.low - 1e-8:
                rate = min(1, max(0, (point[j] - old.low) / old.length))
                if rate > 0.9999:
                    rate = 1
                if rate < 0.0001:
                    rate = 0
                v[j] += delta * rate
            if math.dist(v, point) > 1e-13:
                struct.pack_into("<3f", buffer, pos, *v)
                count += 1
            p0.append(point)
            p1.append(v)
        lo = list(box[6:9])
        hi = list(box[3:6])
        for axis in range(3):
            lo[axis] += min(p[axis] for p in p1) - min(p[axis] for p in p0)
            hi[axis] += max(p[axis] for p in p1) - max(p[axis] for p in p0)
        if not similar(lo, box[6:9]) or not similar(hi, box[3:6]):
            put(buffer, t.end + 12, *nd.bounds(lo, hi))
    check(count > 0)
    no_inversions(data, bytes(buffer))
    return bytes(buffer)


def change(raw, fields, display=None):
    check(len(fields) == 1)
    before = recognize(raw, display, next(iter(fields)))
    s = before.profile
    new = fields[s.key] / 1000
    delta = new - s.length
    check(0.3 * s.length < new < 3 * s.length and not near(new, s.length))
    data = body.payload(raw, display)
    records = body.local_bodies(data[LOCAL])
    start, end, x = records[0]
    item = data[LOCAL][start:end]
    rewritten, pairs = translate(x, s, delta)
    xt = body.encode(item, rewritten)
    if s.foot:
        dims = []
        for idx in (0, 1):
            av = [p[idx] for p, q in pairs]
            bv = [q[idx] for p, q in pairs]
            dims.append((max(av) - min(av), max(bv) - min(bv)))
        (w0, w1), (h0, h1) = dims
        volume = delta * (2 * w0 * h0 + w1 * h0 + w0 * h1 + 2 * w1 * h1) / 6
        area = None
    else:
        volume = abs(s.surface) * delta
        area = s.perimeter * delta
    props = body.compare(item, xt, volume, area, precise=True)
    lo = list(before.envelope[6:9])
    hi = list(before.envelope[3:6])
    if s.foot:
        lo[s.axis] -= delta
    else:
        hi[s.axis] += delta
    after = replace(before, envelope=nd.bounds(lo, hi), profile=replace(s, high=s.high + delta))
    after.shifted = pairs
    edits = {
        LOCAL: body.replace_local(data[LOCAL], records, {0: xt}),
        nd.CONFIG: body.mass_delta(data[nd.CONFIG], [props]),
    }
    mesh = None
    if before.face_boxes:
        mesh = reshape(data[nd.DISPLAY], before, after)
        if display is None:
            edits[nd.DISPLAY] = mesh
        check(
            math.dist(prism.range_box([b for t, b in prism.table_boxes(mesh)])[3:9], after.envelope[3:9])
            < 2e-7
        )
    prism.header_edits(raw, before.envelope, after.envelope, edits)
    saved = nd.rewrite(raw, edits)
    restored = recognize(saved, mesh if display is not None else None)
    check(restored.profile.key == s.key and near(restored.profile.length, new), "直壁段高度回读不符。")
    return before, after, saved
