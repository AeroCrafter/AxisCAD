"""Isolate a cylindrical boss ending in one plane, including paired surface trims."""

import math
import struct
from dataclasses import dataclass, replace

import NativeBodyEdit as edit
import NativeBores as bores
import NativeDepth as nd
import NativeExtruded as prism
import NativeGeometry as ng
from NativeDepth import check, put, doubles, near, similar
from NativeRecognition import LOCAL, walk
from NativeSolve import add
from SWMotion import dot, scale, vector


@dataclass
class Boss:
    index: int
    face: int
    normal: tuple
    center: tuple
    length: float
    r: float
    wall_ids: tuple
    cap_id: int
    vertices: tuple
    curves: tuple

    @property
    def key(self):
        return f"IB{self.index + 1}.{self.face}"


@dataclass
class Feature(prism.SolidFeature):
    profile: Boss = None


def restricted(loop, table):
    lp = table[loop].values
    check(not lp["next"])
    return list(walk(table, lp["halfedge"], "forward"))


def detect(table, face, index):
    cap = face.values
    plane = table[cap["surface"]]
    check(plane.name == "PLANE")
    d = plane.values
    normal = tuple(scale(d["normal"], -1 if cap["sense"] != d["sense"] else 1))
    check(near(math.hypot(*normal), 1))
    handles = restricted(cap["loop"], table)
    check(len(handles) == 2)
    walls = set()
    points = set()
    for h in handles:
        f = table[table[table[h["other"]].values["loop"]].values["face"]]
        s = table[f.values["surface"]]
        check(
            s.name == "CYLINDER"
            and s.values["sense"] == f.values["sense"]
            and near(abs(dot(normal, s.values["axis"])), 1)
        )
        walls.add(s.index)
        points.add(table[h["vertex"]].values["point"])
    check(len(points) == len(walls) == 2)
    lengths = []
    center = r = None
    curves = set()
    for wall in sorted(walls):
        s = table[wall].values
        origin = s["pvec"]
        c = add(origin, scale(normal, dot(vector(d["pvec"], origin), normal)))
        radius = s["radius"]
        check(1e-5 < radius < 1)
        if lengths:
            check(near(r, radius) and similar(center, c))
        center = c
        r = radius
        sides = restricted(table[s["owner"]].values["loop"], table)
        check(len(sides) == 4)
        heights = []
        for h in sides:
            vertex = table[table[h["vertex"]].values["point"]]
            p = vertex.values["pvec"]
            v = vector(center, p)
            z = dot(v, normal)
            check(near(math.hypot(*vector(v, scale(normal, z))), r))
            heights.append(z)
            if vertex.index in points:
                check(near(z, 0))
            other = table[h["other"]].values
            adj = table[table[other["loop"]].values["face"]]
            identifier = adj.values["surface"]
            check(
                identifier in walls
                or (
                    table[identifier].name == "CONE"
                    and near(abs(dot(table[identifier].values["axis"], normal)), 1.0)
                )
                or (
                    table[identifier].name == "PLANE"
                    and near(abs(dot(table[identifier].values["normal"], normal)), 1.0)
                )
            )
            for half in (h, other):
                curve = half["curve"] or table[half["edge"]].values["curve"]
                check(curve)
                curves.add(curve)
        height = max(heights)
        check(
            0.00005 < height < 1
            and sum(near(v, 0) for v in heights) == 2
            and sum(near(v, height) for v in heights) == 2
        )
        lengths.append(height)
    check(near(*lengths))
    return Boss(
        index,
        cap["node_id"],
        normal,
        tuple(center),
        height,
        r,
        tuple(walls),
        plane.index,
        tuple(points),
        tuple(curves),
    )


def tables(data, pin, faces=None):
    cap = []
    walls = []
    n = pin.normal
    r = pin.r
    c = pin.center
    origin = vector(c, scale(n, pin.length))
    ext = [r * math.sqrt(max(0.0, 1.0 - v * v)) for v in n]
    box = nd.bounds(
        [min(a, b) - e for a, b, e in zip(c, origin, ext)], [max(a, b) + e for a, b, e in zip(c, origin, ext)]
    )
    if faces is None:
        faces = prism.table_boxes(data)
    for t, local in faces:
        if not prism.within(local, box, 1.2e-5):
            continue
        start, count = t.descriptors[1]
        if count < 3:
            continue
        samples = [struct.unpack_from("<3f", data, start + i * 12) for i in range(count)]
        heights = [dot(vector(c, p), n) for p in samples]
        if min(heights) < -5e-7 or min(heights) > 5e-7:
            continue
        sizes = [math.hypot(*vector(vector(c, p), scale(n, h))) for p, h in zip(samples, heights)]
        if abs(max(sizes) - r) > 1e-6:
            continue
        if max(heights) < 5e-7:
            cap.append((t, local))
        elif abs(max(heights) - pin.length) < 5e-7 and min(sizes) > r * 0.9:
            walls.append((t, local))
    check(len(cap) == 1 and len(walls) == 2, "圆柱凸台与显示记录不符。")
    return cap[0], walls


def recognize(raw, display=None):
    s = edit.payload(raw, display)
    records = edit.local_bodies(s[LOCAL])
    faces = prism.table_boxes(s[nd.DISPLAY])
    env = doubles(s[nd.LW], 4, 10)
    for i, (a, b, x) in enumerate(records):
        if len(records) > 1 and len(x) > 112000:
            continue
        nodes = ng.parse(x)
        table = {q.index: q for q in nodes}
        found = []
        for q in nodes:
            if q.name != "FACE":
                continue
            try:
                pin = detect(table, q, i)
                if faces:
                    tables(s[nd.DISPLAY], pin, faces)
                found.append(pin)
            except (ValueError, IndexError, KeyError, struct.error):
                continue
        if found:
            try:
                edit.solid(s[LOCAL][a:b])
            except (ValueError, RuntimeError, KeyError, IndexError):
                continue
            # Stable identity after length changes, independent of render tessellation order.
            choice = min(found, key=lambda v: v.face)
            return Feature([], env, bores.signature([b for t, b in faces]), profile=choice)
    raise ValueError("无法核对圆柱凸台与端面。")


def label(shape, history, raw):
    pin = shape.profile
    history.append(
        dict(
            number="recovered",
            type="RecognizedBoss",
            name="识别特征 · 圆柱凸台",
            state="active",
            config=history[0]["config"],
            dimensions=[dict(name="D1", unit="m", value=pin.length)],
        )
    )
    item = dict(
        key=pin.key,
        name="D1",
        title="凸台高度",
        feature="recovered",
        mm=round(pin.length * 1000, 7),
        coordinates=f"实体 {pin.index + 1} · Ø{pin.r * 2000:.6g} mm",
    )
    return dict(fields=[item], sha=nd.digest(raw), mm=0)


def modify(x, pin, delta):
    out = bytearray(x)
    table = {n.index: n for n in ng.parse(x)}
    target = scale(pin.normal, delta)

    def move(p):
        return add(p, target) if near(dot(vector(p, pin.center), pin.normal), 0) else p

    plane = table[pin.cap_id]
    point = plane.values["pvec"]
    prism.write_node(out, plane, 72, point, add(point, target))
    for key in pin.vertices:
        q = table[key]
        v = q.values["pvec"]
        prism.write_node(out, q, 24, v, move(v))
    touched = set()
    for index in pin.curves:
        q = table[index]
        d = q.values
        if q.name == "LINE":
            check(near(abs(dot(d["direction"], pin.normal)), 1))
        elif q.name == "CIRCLE":
            check(near(d["radius"], pin.r))
            v = d["centre"]
            prism.write_node(out, q, 80, v, move(v))
        else:
            check(q.name == "TRIMMED_CURVE")
            p1, p2 = d["point_1"], d["point_2"]
            if move(p1) == p1 and move(p2) == p2:
                continue
            prism.write_node(out, q, 64, [*p1, *p2], [*move(p1), *move(p2)])
            basis = table[d["basis_curve"]]
            check(basis.name == "SP_CURVE")
            surf = table[basis.values["surface"]]
            if surf.index == pin.cap_id:
                continue
            check(surf.index in pin.wall_ids)
            bcurve = table[basis.values["b_curve"]]
            curve = table[bcurve.values["nurbs"]].values
            check(curve["vertex_dim"] == 2 and not curve["rational"])
            poles = table[curve["bspline_vertices"]]
            if poles.index in touched:
                continue
            touched.add(poles.index)
            # The cylindrical surface is not moved. Its v coordinate is the
            # signed axial distance from the original parameter-space origin.
            axis = surf.values["axis"]
            zero = surf.values["pvec"]
            u = dot(vector(pin.center, zero), axis)
            old = poles.values["vertices"]
            new = list(old)
            for j in range(1, len(old), 2):
                if near(old[j], u):
                    new[j] += dot(axis, target)
            check(new != old and len(old) == 4, "圆柱轴向参数不唯一。")
            prism.write_node(out, poles, 8 * len(old), old, new)
    return out


def reshape(data, before, after):
    from NativeParameters import no_inversions

    pin = before.profile
    delta = after.profile.length - pin.length
    cap, walls = tables(data, pin)
    result = bytearray(data)
    for t, box in [cap, *walls]:
        upper = list(box[3:6])
        lower = list(box[6:9])
        if t == cap[0]:
            upper = add(upper, scale(pin.normal, delta))
            lower = add(lower, scale(pin.normal, delta))
        else:
            for i, x in enumerate(pin.normal):
                if x > 0:
                    upper[i] += delta * x
                if x < 0:
                    lower[i] += delta * x
        put(result, t.end + 12, *nd.bounds(lower, upper))
        start, count = t.descriptors[1]
        for pos in range(start, start + 12 * count, 12):
            v = struct.unpack_from("<3f", data, pos)
            rate = 1 - dot(vector(pin.center, v), pin.normal) / pin.length
            if t == cap[0] or rate > 0.9999:
                rate = 1.0
            elif rate < 0.0001:
                continue
            struct.pack_into("<3f", result, pos, *add(v, scale(pin.normal, delta * rate)))
    no_inversions(data, bytes(result))
    return bytes(result)


def change(raw, fields, display=None):
    before = recognize(raw, display)
    pin = before.profile
    check(set(fields) == {pin.key})
    value = fields[pin.key] * 0.001
    check(0.25 * pin.length < value < 3 * pin.length and not near(value, pin.length))
    delta = value - pin.length
    data = edit.payload(raw, display)
    records = edit.local_bodies(data[LOCAL])
    a, b, x = records[pin.index]
    item = data[LOCAL][a:b]
    changed = edit.encode(item, modify(x, pin, delta))
    props = edit.compare(item, changed, math.pi * pin.r**2 * delta, math.tau * pin.r * delta)
    patch = {
        LOCAL: edit.replace_local(data[LOCAL], records, {pin.index: changed}),
        nd.CONFIG: edit.mass_delta(data[nd.CONFIG], [props]),
    }
    after = replace(
        before, profile=replace(pin, length=value, center=add(pin.center, scale(pin.normal, delta)))
    )
    mesh = None
    if before.face_boxes:
        mesh = reshape(data[nd.DISPLAY], before, after)
        newenv = prism.range_box([b for t, b in prism.table_boxes(mesh)])
        if display is None:
            patch[nd.DISPLAY] = mesh
        prev = prism.range_box([b for t, b in prism.table_boxes(data[nd.DISPLAY])])
        if not similar(prev[3:9], newenv[3:9]):
            check(similar(prev[3:9], before.envelope[3:9]))
            after.envelope = newenv
    else:
        # A detached virtual component has no display. Recompute extrema for
        # the moved cap from its analytic circle rather than a render cache.
        old = before.envelope
        lo = list(old[6:9])
        hi = list(old[3:6])
        for j, proj in enumerate(pin.normal):
            extent = pin.r * math.sqrt(max(0.0, 1 - proj * proj))
            if proj > 0 and near(pin.center[j] + extent, hi[j]):
                hi[j] += proj * delta
            if proj < 0 and near(pin.center[j] - extent, lo[j]):
                lo[j] += proj * delta
        after.envelope = nd.bounds(lo, hi)
    prism.header_edits(raw, before.envelope, after.envelope, patch)
    saved = nd.rewrite(raw, patch)
    back = recognize(saved, mesh if display is not None else None)
    check(back.profile.key == pin.key and near(back.profile.length, value), "凸台高度无法回读。")
    return before, after, saved
