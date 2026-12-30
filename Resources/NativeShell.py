"""Edit a rectangular loft shell without changing the outside support surfaces.

The sight or clearance body can be hidden in a part but present in assembly
display lists. Check the persistent shell owner, the four offsets, all boundary
loops and the saved vertices. Never infer a thickness from a triangle strip.
"""

from collections import Counter, defaultdict
from dataclasses import dataclass, replace
import math
import struct

import NativeBodyEdit as body
import NativeBores as bores
import NativeDepth as nd
import NativeEndFace as end
import NativeExtruded as prism
import NativeGeometry as geom
from NativeDepth import check, doubles, near, put
from NativeDimensions import expect
from NativeRecognition import walk
from NativeSolve import add, translation, UNIT
from SWMotion import dot, vector, scale


def boundary(u, face):
    for loop in walk(u, face.values["loop"], "next"):
        ring = []
        for he in walk(u, loop["halfedge"], "forward"):
            point = u[u[he["vertex"]].values["point"]]
            curve = u[he["curve"] or u[he["edge"]].values["curve"]]
            check(point.name == "POINT")
            ring.append((point, curve))
        check(len(ring) >= 3)
        yield ring


def same(a, b, tol=1e-9):
    return math.dist(a, b) < tol


def normal(u, face):
    plane = u[face.values["surface"]]
    check(plane.name == "PLANE")
    return scale(plane.values["normal"], 1 if plane.values["sense"] == face.values["sense"] else -1)


def shell_measures(axis, points, walls):
    """Integrate a bilinear width-height product and the four trapezoids."""
    levels = sorted(p[axis] for p in points.values())
    length = levels[-1] - levels[0]
    check(length > 1e-5)
    wh = []
    area = 0.0
    for z in (levels[0], levels[-1]):
        group = [p for p in points.values() if near(p[axis], z)]
        check(len(group) == 4)
        dims = []
        for j in range(3):
            if j == axis:
                continue
            a, b, c, d = sorted(p[j] for p in group)
            check(near(a, b) and near(c, d) and d - a > 1e-5)
            dims.append(d - a)
        wh.append(dims)
        area -= math.prod(dims)
    (a, b), (c, d) = wh
    for loop in walls:
        p, q, r, s = [points[i] for i in loop]
        v, w = vector(p, r), vector(q, s)
        area += 0.5 * math.sqrt(dot(v, v) * dot(w, w) - dot(v, w) ** 2)
    return -length * (2 * a * b + a * d + b * c + 2 * c * d) / 6, area


def poly_mesh(data, before, after, faces, *, outer=frozenset()):
    """Match complete analytic face vertex sets, including both loops of either end."""
    from NativeParameters import no_inversions

    out = bytearray(data)
    targets = {}
    for ids in faces:
        signature = frozenset(ids)
        check(signature not in targets)
        targets[signature] = prism.point_bounds([before[i] for i in ids])
    seen = set()
    for t, box in prism.table_boxes(data):
        first, count = t.descriptors[1]
        if count > 2 * len(before):
            continue
        possible = [ids for ids, bounds in targets.items() if same(box[3:9], bounds[3:9], 3e-7)]
        if not possible:
            continue
        vertices = list(struct.iter_unpack("<3f", data[first : first + 12 * count]))
        check(len(vertices) == count)
        ids = []
        for p in vertices:
            hits = [i for i, q in before.items() if same(p, q, 1e-7)]
            check(len(hits) == 1, "装配中的轮廓与原实体顶点不符。")
            ids.append(hits[0])
        index = frozenset(ids)
        check(index in possible and index not in seen)
        seen.add(index)
        check(all(i in after or i in outer for i in ids))
        for j, i in enumerate(ids):
            if i in after:
                struct.pack_into("<3f", out, first + 12 * j, *after[i])
        if not outer.intersection(index):
            check(same(box[3:9], targets[index][3:9]))
            put(out, t.end + 12, *prism.point_bounds([after[i] for i in ids]))
    check(seen == targets.keys(), "装配中的范围实体缺少可核对的完整轮廓。")
    no_inversions(data, bytes(out))
    return bytes(out)


@dataclass
class Shell(bores.Perforated):
    visible: tuple = ()
    corners: dict = None
    outer: frozenset = frozenset()
    faces: tuple = ()

    def match_cache(self, original, cached):
        # A renamed part must account for every displayed part face and
        # exactly the ten extra faces that reshape() verifies independently.
        return len(cached) == len(original) + len(self.faces) and Counter(original) <= Counter(cached)

    def reshape(self, data, after):
        return poly_mesh(data, self.corners, after.corners, self.faces, outer=self.outer)


def layout(s, history, source, update=None):
    active = [row for row in history if row["state"] == "active"]
    check(len(active) >= 2 and active[-1]["type"] == "moShell_c" and active[-2]["type"] == "moBlend_c")
    loft, shell = active[-2:]
    check(len(shell["dimensions"]) == 1)
    dim = shell["dimensions"][0]
    thickness = dim["value"]
    check(dim["unit"] == "m" and 1e-6 < thickness < 0.05)
    positions = end.parameter(s[nd.FEATURES], shell, dim)
    key = "EH" + shell["number"] + dim["name"]
    field = bores.field(key, shell, dim["name"], "抽壳壁厚", thickness * 1000)
    xt = bytearray(geom.transmit(s[nd.BODY], 0))
    u = {q.index: q for q in geom.parse(xt)}
    faces = [q for q in u.values() if q.name == "FACE"]
    check(len(faces) == 10 and sum(q.name == "BODY" for q in u.values()) == 1)
    walls = [q for q in faces if source.faces[q.index] == {shell["number"]}]
    # Keys in LocalBodies and the feature partition are separate namespaces.
    # Disambiguate repeated face numbers only against the imported base bodies.
    imported = {row["number"] for row in active if row["type"] == "moBaseBody_c"}
    outside = [q for q in faces if source.faces[q.index] - imported == {loft["number"]}]
    check(len(walls) == 4 and len(outside) == 6)
    planes = {}
    points = {}
    equations = defaultdict(list)
    lines = defaultdict(set)
    all_faces = []
    outer = set()
    rings = []
    ends = []
    for face in walls + outside:
        surf = u[face.values["surface"]]
        n = normal(u, face)
        loops = list(boundary(u, face))
        check(all(len(loop) == 4 for loop in loops))
        ids = []
        for loop in loops:
            for p, curve in loop:
                pos = p.values["pvec"]
                check(abs(dot(n, vector(pos, surf.values["pvec"]))) < 1e-8)
                points[p.index] = tuple(pos)
                ids.append(p.index)
        all_faces.append(tuple(ids))
        if face in walls:
            check(len(loops) == 1)
            opposite = [q for q in outside if dot(n, normal(u, q)) < -1 + 1e-11]
            check(len(opposite) == 1)
            ref = u[opposite[0].values["surface"]].values["pvec"]
            check(near(dot(n, vector(surf.values["pvec"], ref)), thickness))
            planes[surf.index] = n
            rings.append(tuple(ids))
            for pt, curve in loops[0]:
                check(curve.name == "LINE")
                equations[pt.index].append(n)
                for i in ids:
                    diff = vector(points[i], curve.values["pvec"])
                    v = curve.values["direction"]
                    if same(diff, scale(v, dot(v, diff))):
                        lines[curve.index].add(i)
        elif len(loops) == 2:
            ends.append(n)
        else:
            check(len(loops) == 1)
            outer.update(ids)
    check(len(ends) == 2 and dot(*ends) < -1 + 1e-10)
    axis = max(range(3), key=lambda i: abs(ends[0][i]))
    check(near(abs(ends[0][axis]), 1))
    check(
        len(planes) == 4
        and len(points) == 16
        and len(lines) == 12
        and len(equations) == len(outer) == 8
        and outer.isdisjoint(equations)
    )
    check(all(len(v) == 2 for v in lines.values()))
    if update is None:
        return field
    check(set(update) == {key})
    value = update[key] * 0.001
    delta = value - thickness
    check(1e-5 < value < 0.05 and abs(delta) > 1e-9, "请指定有效的新壁厚。")
    moving = {i: points[i] for i in equations}
    shifts = {}
    moved = {}
    for i, pair in equations.items():
        check(len(pair) == 2 and abs(dot(*pair)) < 0.99)
        bias = translation([(a, delta, "壳体内壁") for a in pair] + [(UNIT[axis], 0, "端面")])
        shifts[i] = bias
        moved[i] = add(points[i], bias)
        prism.write_node(xt, u[i], 24, points[i], moved[i])
    for i, n in planes.items():
        p = u[i].values["pvec"]
        prism.write_node(xt, u[i], 72, p, add(p, scale(n, delta)))
    for i, (a, b) in lines.items():
        p = u[i].values["pvec"]
        v = u[i].values["direction"]
        for point in (points[a], points[b]):
            diff = vector(point, p)
            check(same(diff, scale(v, dot(v, diff))))
        change = vector(shifts[a], shifts[b])
        check(same(change, scale(v, dot(v, change))))
        prism.write_node(xt, u[i], 48, p, add(p, shifts[a]))
    for ring in rings:
        for a, b in zip(ring, ring[1:] + ring[:1]):
            check(dot(vector(moving[a], moving[b]), vector(moved[a], moved[b])) > 0, "壳体内壁已相交。")
    dv, da = vector(shell_measures(axis, moved, rings), shell_measures(axis, moving, rings))
    f = bytearray(s[nd.FEATURES])
    for pos, sign in positions:
        expect(f, (pos,), sign * thickness, sign * value)
    dim["value"] = value
    boxes = [box for t, box in prism.table_boxes(s[nd.DISPLAY])]
    env = doubles(s[nd.LW], 4, 10)
    old = Shell(
        [],
        env,
        bores.signature(boxes),
        visible=prism.range_box(boxes),
        corners=points,
        outer=frozenset(outer),
        faces=tuple(all_faces),
    )
    # The shell lies outside the stand-alone visible extent. Keep the user's
    # display state and mass of the visible electronics intact.
    check(all(not prism.within(prism.point_bounds([points[i]]), old.visible) for i in points))
    new = replace(old, corners=moved)
    data = body.encode(s[nd.BODY], xt)
    props = body.compare(s[nd.BODY], data, dv, da, precise=True)
    edits = {nd.FEATURES: f, nd.BODY: data}
    for at, c, volume, area, m, inertia in body.properties(s[nd.CONFIG]):
        check(area * 1e6 < min(props[0]["area_mm2"], props[2]["area_mm2"]))
    return old, new, edits


def change(s, raw, fields, history, source):
    old, new, edits = layout(s, history, source, fields)
    return old, new, nd.rewrite(raw, edits), history
