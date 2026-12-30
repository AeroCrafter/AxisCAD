"""Native paired profile features that bound an optical or clearance volume.

A hidden region keeps its actual sketch points and dimensions even if the part
tessellation only contains the imported hardware. Preserve the latter and
replace just the corresponding support faces in each assembly.
"""

from dataclasses import dataclass, replace
import math
import struct

import NativeBodyEdit as body
import NativeBores as bores
import NativeDepth as nd
import NativeExtruded as prism
import NativeGeometry as geom
from NativeDepth import check, doubles, near, put, similar
from NativeDimensions import expect
from NativeShell import boundary, poly_mesh, same
from NativeSolve import add
from NativeTurn import distance
from SWMotion import scale, vector
from SWProfile import walk_numbers


def col(f, a, b, val, count, *, before=None):
    """Locate only an expected number of equal coordinates in one feature."""
    check(abs(val) > 1e-9 and 0 < a < b <= len(f))
    found = [i for i in walk_numbers(f, val) if a <= i and i + 8 <= b]
    check(len(found) == count, "原草图的点或尺寸标注数量有变化。")
    if before is not None:
        check(sum(f[i - 2 : i] == b"\x1e\0" for i in found) == before)
    return found


def angle(sk):
    dims = [
        d
        for d in sk["dimensions"]
        if d.get("kind") == "angle" and d.get("role") == "driving" and d["unit"] == "rad"
    ]
    check(len(dims) == 1 and 0.01 < dims[0]["value"] < 1.5)
    return dims[0]["value"]


@dataclass
class Pyramid(bores.Perforated):
    corners: dict = None
    faces: tuple = ()

    def reshape(self, data, after):
        return poly_mesh(data, self.corners, after.corners, self.faces)


def pyramid(s, rows, u, xt, f, env, signature, update):
    a, b, c, d = rows
    check(b["type"] == d["type"] == "moICE_c")
    check(
        all(
            similar(p, q)
            for p, q in zip(
                a["plane"] + c["plane"],
                [(0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 0), (1, 0, 0), (0, 0, -1)],
                strict=True,
            )
        )
    )
    sizes = [
        q
        for q in a["dimensions"]
        if q.get("kind") == "distance" and q.get("role") == "driving" and q["unit"] == "m"
    ]
    check(len(sizes) == 1 and len(a["corners"]) == len(c["corners"]) == 6)
    length = sizes[0]["value"]
    apex = max(x for x, y in a["corners"])
    base = apex - length
    y, z = (math.tan(angle(sk)) * length for sk in (a, c))
    check(len(b["dimensions"]) == 1 and len(d["dimensions"]) == 1)
    span = b["dimensions"][0]["value"] / 2
    check(
        b["dimensions"][0]["unit"] == d["dimensions"][0]["unit"] == "m"
        and z < span
        and y < d["dimensions"][0]["value"]
    )
    key = "EV" + a["number"] + sizes[0]["name"]
    field = dict(
        bores.field(key, a, sizes[0]["name"], "视场距离", length * 1000),
        note="修改原视场轮廓，保持两张草图的视角和镜头实体。",
    )
    start, stop, second, end = [bores.feature_start(f, r) for r in rows]
    offsets = distance(f, start, stop, sizes[0])
    check(similar(env[4:9], (y, z, base, -y, -z)) and env[3] > apex)
    refs = []
    for sk, lo, hi, h, n, nt, nplus, nminus in [
        (a, start, stop, y, 6, 3, 3, 2),
        (c, second, end, z, 8, 5, 2, 1),
    ]:
        check(
            all(sum(same(q, pt) for q in sk["corners"]) == 2 for pt in ((apex, 0), (base, h), (base, -h)))
        )
        coords = col(f, lo, hi, base, n, before=nt)
        positive = col(f, lo, hi, h, nplus)
        negative = col(f, lo, hi, -h, nminus)
        check(all(i - 8 in coords for i in positive + negative))
        check(all(any(near(abs(doubles(f, i + 8, 1)[0]), v) for v in (0, h, span)) for i in coords))
        refs.append((coords, h, positive, negative))
    points = {}
    faces = []
    supports = {}
    for q in u.values():
        if q.name != "FACE":
            continue
        surf = u[q.values["surface"]]
        check(surf.name == "PLANE")
        loops = list(boundary(u, q))
        check(len(loops) == 1)
        ids = []
        for pt, line in loops[0]:
            check(line.name == "LINE")
            points[pt.index] = tuple(pt.values["pvec"])
            ids.append(pt.index)
            supports[line.index] = 48
        supports[surf.index] = 72
        faces.append(tuple(ids))
    check(len(points) == 5 and len(supports) == 13 and sorted(map(len, faces)) == [3, 3, 3, 3, 4])
    check(
        all(
            any(same(pt, v) for v in points.values())
            for pt in [(apex, 0, 0)] + [(base, i, j) for i in (y, -y) for j in (z, -z)]
        )
    )
    check(sum(q.name == "POINT" for q in u.values()) == len(points))
    if update is None:
        return field
    check(set(update) == {key})
    new = update[key] * 0.001
    ratio = new / length
    check(
        not near(ratio, 1)
        and 0.5 < ratio < 1.5
        and z * ratio < span
        and y * ratio < d["dimensions"][0]["value"],
        "新视场超出了草图和切除的共同范围。",
    )
    high = (env[3], y * ratio, z * ratio)
    low = (apex - new, -y * ratio, -z * ratio)
    box = nd.bounds(low, high)
    check(all(prism.within(q, box) for q in signature))
    expect(f, offsets, length, new)
    sizes[0]["value"] = new
    for sk, (coords, h, positive, negative) in zip((a, c), refs):
        expect(f, coords, base, apex - new)
        expect(f, positive, h, h * ratio)
        expect(f, negative, -h, -h * ratio)
        sk["corners"] = [(apex - new, v * ratio) if near(x, base) else (x, v) for x, v in sk["corners"]]
    moved = {}
    for i, off in {**supports, **dict.fromkeys(points, 24)}.items():
        p = u[i].values["pvec"]
        # Keep the independent thickness of the first extrusion. Only move
        # a line or plane anchor where its support actually changes.
        dst = list(p)
        if near(p[0], base):
            dst[0] = apex - new
        if near(abs(p[1]), y):
            dst[1] = p[1] * ratio
        if near(abs(p[2]), z):
            dst[2] = p[2] * ratio
        if i in points:
            moved[i] = tuple(dst)
        if dst != list(p):
            prism.write_node(xt, u[i], off, p, dst)
    volume = 4 * y * z * length / 3
    area = 4 * y * z + 2 * y * math.hypot(z, length) + 2 * z * math.hypot(y, length)
    old = Pyramid([], env, signature, corners=points, faces=tuple(faces))
    after = replace(old, envelope=box, corners=moved)
    return old, after, volume * (ratio**3 - 1), area * (ratio**2 - 1), True


@dataclass
class Dome(bores.Perforated):
    center: tuple = ()
    radius: float = 0.0

    def bounds(self):
        x, y, z = self.center
        r = self.radius
        return [nd.bounds((x - r, y, z - r), (x + r, top, z + r)) for top in (y, y + r)]

    def reshape(self, data, after):
        from NativeParameters import no_inversions

        out = bytearray(data)
        seen = set()
        boxes = []
        for t, box in prism.table_boxes(data):
            ix = [j for j, q in enumerate(self.bounds()) if same(q[3:9], box[3:9])]
            if not ix:
                boxes.append(box)
                continue
            j = ix[0]
            check(j not in seen)
            seen.add(j)
            dst = after.bounds()[j]
            put(out, t.end + 12, *dst)
            boxes.append(dst)
            first, n = t.descriptors[1]
            check(n >= 3)
            for i in range(first, first + 12 * n, 12):
                v = vector(struct.unpack_from("<3f", data, i), self.center)
                size = math.hypot(*v)
                check(
                    (abs(size - self.radius) < 1e-7 and v[1] >= -1e-7)
                    if j
                    else (abs(v[1]) < 1e-7 and size <= self.radius + 1e-7)
                )
                pt = add(self.center, scale(v, after.radius / self.radius))
                struct.pack_into("<3f", out, i, *pt)
        check(
            seen == {0, 1} and same(prism.range_box(boxes)[3:9], after.envelope[3:9]),
            "范围体与装配的球面边界不符。",
        )
        no_inversions(data, bytes(out))
        return bytes(out)


def hemisphere(s, rows, u, xt, f, env, signature, update):
    a, b, c, d = rows
    check(b["type"] == "moRevolution_c" and d["type"] == "moICE_c")
    check(
        all(
            similar(p, q)
            for p, q in zip(
                a["plane"][1:] + c["plane"],
                [(-1, 0, 0), (0, 0, -1), (0, 0, 0), (0, 0, -1), (0, 1, 0)],
                strict=True,
            )
        )
    )
    check(len(b["dimensions"]) == 1 and near(b["dimensions"][0]["value"], math.tau))
    by_kind = {}
    for q in u.values():
        if q.name in ("SPHERE", "PLANE", "CIRCLE"):
            check(q.name not in by_kind)
            by_kind[q.name] = q
    check(len(by_kind) == 3 and sum(q.name == "FACE" for q in u.values()) == 2)
    sphere, circle, plane = (by_kind[name] for name in ("SPHERE", "CIRCLE", "PLANE"))
    x, y, z = center = tuple(sphere.values["centre"])
    r = sphere.values["radius"]
    check(similar(circle.values["centre"], center) and near(circle.values["radius"], r))
    check(similar(plane.values["normal"], (0, 1, 0)) and near(plane.values["pvec"][1], y))
    check(similar(a["plane"][0], (0, y, 0)) and near(plane.values["pvec"][2], z + r))
    check(same(env[4:7], (y + r, z + r, x - r)) and near(env[8], z - r))
    dims = [
        q
        for q in a["dimensions"]
        if q.get("kind") == "diameter"
        and q.get("role") == "driving"
        and q.get("reference")
        and near(q["value"], r * 2)
    ]
    check(len(dims) == 1 and len(a["corners"]) == 2 and len(c["corners"]) == 8)
    dim = dims[0]
    key = "EV" + a["number"] + dim["name"]
    field = dict(
        bores.field(key, a, dim["name"], "半球范围直径", r * 2000),
        note="同步旋转轮廓和切除边界，保留相机本体。",
    )
    start, stop, second, end = [bores.feature_start(f, row) for row in rows]
    at, anchor = bores.driver(f, start, stop, dim)
    refs = [at, anchor, anchor + 258, anchor + 300, anchor + 316]
    check(all(near(doubles(f, i, 1)[0], 2 * r) for i in refs))
    pts = []
    for sign in (-1, 1):
        arc_x = -x + sign * r
        cut_x = -z + sign * r
        check(any(similar(pt, (arc_x, -z)) for pt in a["corners"]))
        check(sum(near(pt[0], cut_x) for pt in c["corners"]) == 4)
        arc = col(f, start, stop, arc_x, 1, before=1)
        check(near(doubles(f, arc[0] + 8, 1)[0], -z))
        drawing = [anchor + t for t in ((24, 48) if sign < 0 else (72, 96))]
        check(all(similar(doubles(f, i - 8, 2), (-x, cut_x)) for i in drawing))
        sides = col(f, second, end, cut_x, 2 if sign < 0 else 5, before=2 if sign < 0 else 3)
        check(all(any(similar(doubles(f, i, 2), pt) for pt in c["corners"]) for i in sides))
        pts.append((sign, arc_x, arc, cut_x, drawing + sides))
    rev = col(f, stop, second, x - r, 1)[0]
    check(similar(doubles(f, rev - 8, 5), (2 * r, x - r, y, z, 1)))
    refs.append(rev - 8)
    projected = col(f, end, len(f), z - r, 3)
    limit = abs(plane.values["pvec"][0])
    check(similar(doubles(f, projected[0] - 16, 6), (limit, y, z - r, -limit, y, z - r)))
    check(similar(doubles(f, projected[2] - 8, 4), (-limit, z - r, -y, 1)))
    if update is None:
        return field
    check(set(update) == {key})
    nr = update[key] / 2000
    check(
        not near(nr, r)
        and nr > 0.001
        and abs(x) + nr < limit
        and nr < y - min(pt[1] for pt in c["corners"])
        and x + nr < env[3],
        "半球超出原切除范围。",
    )
    box = nd.bounds((x - nr, env[7], z - nr), (env[3], y + nr, z + nr))
    check(all(prism.within(q, box) for q in signature))
    expect(f, refs, r * 2, nr * 2)
    expect(f, (rev,), x - r, x - nr)
    expect(f, projected, z - r, z - nr)
    for sign, arc_x, arc, cut_x, other in pts:
        expect(f, arc, arc_x, -x + sign * nr)
        expect(f, other, cut_x, -z + sign * nr)
    dim["value"] = 2 * nr
    for sk, base in [(a, -x), (c, -z)]:
        sk["corners"] = [(base + math.copysign(nr, u0 - base), v) for u0, v in sk["corners"]]
    for node, offset in [(sphere, 56), (circle, 8)]:
        prism.write_node(xt, node, offset, [node.values["radius"]], [nr])
    p = plane.values["pvec"]
    prism.write_node(xt, plane, 72, p, (p[0], y, z + nr))
    old = Dome([], env, signature, center=center, radius=r)
    new = replace(old, envelope=box, radius=nr)
    return old, new, math.tau * (nr**3 - r**3) / 3, 3 * math.pi * (nr**2 - r**2), False


def check_dome(data):
    """Reparametrize a pole-to-pole trim as an equator in the validation copy.

    These two faces share a single closed 3-D circle. There are no p-curves or
    other trims. The plane and circle define which hemisphere is kept. Keeping
    the original poles on the boundary causes an approximate seam in OCCT.
    This changes no transmitted bytes in the output.
    """
    x = bytearray(geom.transmit(data, 0))
    nodes = geom.parse(x)
    spheres = [q for q in nodes if q.name == "SPHERE"]
    check(len(spheres) == 1 and sum(q.name == "EDGE" for q in nodes) == 1)
    sphere = spheres[0]
    edges = [q for q in nodes if q.name == "HALFEDGE"]
    check(len(edges) == 2 and all(not q.values["vertex"] and not q.values["curve"] for q in edges))
    prism.write_node(x, sphere, 48, sphere.values["axis"], (0, 1, 0))
    prism.write_node(x, sphere, 24, sphere.values["x_axis"], (1, 0, 0))
    return body.encode(data, x)


def describe(s, history, source, update=None):
    rows = [row for row in history if row["state"] == "active"][-4:]
    check(len(rows) == 4 and rows[0]["type"] == rows[2]["type"] == "moProfileFeature_c")
    check(
        rows[0].get("plane") and rows[2].get("plane") and rows[0].get("corners") and rows[2].get("corners")
    )
    for sk, op in [(rows[0], rows[1]), (rows[2], rows[3])]:
        check(source.owner(sk["number"]) == op["number"])
    xt = bytearray(geom.transmit(s[nd.BODY], 0))
    u = {q.index: q for q in geom.parse(xt)}
    check(sum(q.name == "BODY" for q in u.values()) == 1)
    owners = {rows[1]["number"], rows[3]["number"]}
    actual = [source.faces[q.index] for q in u.values() if q.name == "FACE"]
    check(all(len(v) == 1 for v in actual) and set().union(*actual) == owners)
    f = bytearray(s[nd.FEATURES])
    env = doubles(s[nd.LW], 4, 10)
    signature = bores.signature([q for t, q in prism.table_boxes(s[nd.DISPLAY])])
    check(signature and not same(env[3:9], prism.range_box(signature)[3:9]))
    operation = hemisphere if rows[1]["type"] == "moRevolution_c" else pyramid
    desc = operation(s, rows, u, xt, f, env, signature, update)
    if update is None:
        return desc
    before, after, dv, da, has_mass = desc
    data = body.encode(s[nd.BODY], xt)
    if isinstance(before, Dome):
        props = body.compare(check_dome(s[nd.BODY]), check_dome(data), dv, da, precise=True)
        for part, values in [(before, props[0]), (after, props[2])]:
            radius = 1000 * part.radius
            check(near(values["volume_mm3"], math.tau * radius**3 / 3))
            check(near(values["area_mm2"], 3 * math.pi * radius**2))
    else:
        props = body.compare(s[nd.BODY], data, dv, da, precise=True)
    patch = {nd.BODY: data, nd.FEATURES: f}
    for pos, c, v, a, m, t in body.properties(s[nd.CONFIG]):
        check(
            (v * 1e9 > props[0]["volume_mm3"] and a * 1e6 > props[0]["area_mm2"])
            if has_mass
            else (v * 1e9 < props[0]["volume_mm3"] and a * 1e6 < props[0]["area_mm2"])
        )
    if has_mass:
        patch[nd.CONFIG] = body.mass_delta(s[nd.CONFIG], [props])
    return before, after, patch


def change(s, raw, fields, history, source):
    before, after, patch = describe(s, history, source, fields)
    prism.header_edits(raw, before.envelope, after.envelope, patch)
    return before, after, nd.rewrite(raw, patch), history
