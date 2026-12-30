"""Edit a native 45-degree chamfer bounded by two complete, planar circles."""

from dataclasses import dataclass, replace
import math
import struct
import sys

import NativeBodyEdit as body
import NativeBores as bores
import NativeDepth as nd
import NativeEndFace as ends
import NativeExtruded as prism
import NativeGeometry as geom
from NativeDepth import check, doubles, near, similar, put
from NativeRecognition import walk


@dataclass
class Corner:
    feature: str
    axis: int
    centre: tuple
    surface: int
    planar: int
    cylindrical: int
    radius: float
    depth: float
    normal: int
    radial: int
    material: int

    @property
    def start(self):
        return self.centre[self.axis]

    @property
    def end(self):
        return self.start + self.depth * self.normal

    @property
    def rim(self):
        return self.radius + self.depth * self.radial

    def material_change(self):
        r = self.radius
        d = self.depth
        volume = self.material * math.pi * (self.radial * r * d * d + d**3 / 3)
        area = math.pi * (math.sqrt(2) * d * (self.rim + r) - 2 * r * d - self.radial * self.rim**2)
        return volume, area

    def bounds(self):
        r = max(self.rim, self.radius)
        return nd.bounds(
            [c - r if i != self.axis else min(self.start, self.end) for i, c in enumerate(self.centre)],
            [c + r if i != self.axis else max(self.start, self.end) for i, c in enumerate(self.centre)],
        )

    def patch(self, x, lookup, new):
        cone = lookup[self.surface]
        origin = cone.values["pvec"]
        shift = self.end - new.end
        if near(origin[self.axis], self.start):
            check(near(cone.values["radius"], self.rim))
            prism.write_node(x, cone, 48, [cone.values["radius"]], [new.rim])
        else:
            check(near(origin[self.axis], self.end) and near(cone.values["radius"], self.radius))
            p = list(origin)
            p[self.axis] -= shift
            prism.write_node(x, cone, 96, origin, p)
        first = lookup[self.planar]
        second = lookup[self.cylindrical]
        prism.write_node(x, first, 8, [first.values["radius"]], [new.rim])
        pt = second.values["centre"]
        p = list(pt)
        p[self.axis] = new.end
        prism.write_node(x, second, 80, pt, p)


@dataclass
class Chamfer(bores.Perforated):
    corners: tuple = ()

    def reshape(self, data, after):
        from NativeParameters import no_inversions

        result = data
        for old, new in zip(self.corners, after.corners, strict=True):
            result = remesh(result, old, new)
        no_inversions(data, result)
        return result


def corner(q, feature, lookup, depth):
    d = q.values
    check(q.name == "CONE" and near(abs(d["sin_half_angle"]), math.sqrt(0.5)))
    face = lookup[d["owner"]]
    j = next(i for i, v in enumerate(d["axis"]) if near(abs(v), 1))
    check(not face.values["next_on_surface"])
    rims = {}
    for loop in walk(lookup, face.values["loop"], "next"):
        he = lookup[loop["halfedge"]].values
        check(he["forward"] == loop["halfedge"] and not he["vertex"])
        other = lookup[he["other"]].values
        check(not other["curve"] and not he["curve"])
        adj = lookup[lookup[other["loop"]].values["face"]]
        surf = lookup[adj.values["surface"]]
        curve = lookup[lookup[he["edge"]].values["curve"]]
        check(surf.name not in rims and curve.name == "CIRCLE" and near(abs(curve.values["normal"][j]), 1))
        check(all(near(curve.values["centre"][i], d["pvec"][i]) for i in range(3) if i != j))
        rims[surf.name] = (surf, curve, 1 if surf.values["sense"] == adj.values["sense"] else -1)
    check(set(rims) == {"PLANE", "CYLINDER"})
    plane, flat, _ = rims["PLANE"]
    cylinder, edge, m = rims["CYLINDER"]
    centre = tuple(flat.values["centre"])
    radius = edge.values["radius"]
    pr = flat.values["radius"] - radius
    z = edge.values["centre"][j] - centre[j]
    check(near(abs(pr), depth) and near(abs(z), depth) and near(cylinder.values["radius"], radius))
    check(near(abs(plane.values["normal"][j]), 1) and near(abs(cylinder.values["axis"][j]), 1))
    check((face.values["sense"] == d["sense"]) == (m > 0))
    return Corner(
        feature,
        j,
        centre,
        q.index,
        flat.index,
        edge.index,
        radius,
        depth,
        1 if z > 0 else -1,
        1 if pr > 0 else -1,
        m,
    )


def inspect(s, history, source):
    available = [q for q in history if q["type"] == "Chamfer_c" and q["state"] == "active"]
    check(available)
    nodes = geom.parse(geom.transmit(s[nd.BODY], 0))
    check(sum(n.name == "BODY" for n in nodes) == 1)
    lookup = {t.index: t for t in nodes}
    boxes = prism.table_boxes(s[nd.DISPLAY])
    result = {}
    for record in available:
        number = record["number"]
        try:
            dim = next(d for d in record["dimensions"] if d["name"] == "D1" and d["unit"] == "m")
            d = dim["value"]
            check(
                0.00001 < d < 0.1
                and any(q["unit"] == "rad" and near(q["value"], math.pi / 4) for q in record["dimensions"])
            )
            indices = [f for f, owners in source.faces.items() if number in owners]
            check(0 < len(indices) <= 24)
            items = []
            for face in indices:
                surf = lookup[lookup[face].values["surface"]]
                item = corner(surf, number, lookup, d)
                check(sum(similar(b[3:9], item.bounds()[3:9]) for t, b in boxes) == 1)
                items.append(item)
            positions = ends.parameter(s[nd.FEATURES], record, dim)
            field = bores.field(
                "EA" + number + dim["name"],
                record,
                dim["name"],
                "倒角距离" if len(items) == 1 else f"倒角距离 × {len(items)}",
                d * 1e3,
            )
            result[field["key"]] = (field, items, positions, dim)
        except (ValueError, StopIteration, KeyError, IndexError, struct.error):
            continue
    check(result, "未识别出封闭的圆周倒角。")
    return result, lookup


def remesh(data, old, new):
    boxes = prism.table_boxes(data)
    j = old.axis
    uv = [i for i in range(3) if i != j]
    cone = [t for t, b in boxes if similar(b[3:9], old.bounds()[3:9])]
    check(len(cone) == 1, "装配内找不到唯一的倒角面。")
    selected = cone[0]
    t0, n = selected.descriptors[1]
    center = old.centre

    def mapped(p):
        v = list(p)
        rate = (p[j] - old.start) / (old.end - old.start)
        check(-0.001 < rate < 1.001)
        if rate < 0.0001:
            rate = 0.0
        if rate > 0.9999:
            rate = 1.0
        prev = old.rim * (1 - rate) + old.radius * rate
        next_radius = new.rim * (1 - rate) + new.radius * rate
        check(0.95 * prev < math.hypot(*(p[k] - center[k] for k in uv)) < 1.001 * prev)
        v[j] = new.start + rate * (new.end - new.start)
        for k in uv:
            v[k] = center[k] + (p[k] - center[k]) * next_radius / prev
        return v

    shared = {}
    for pos in range(t0, t0 + 12 * n, 12):
        p = struct.unpack_from("<3f", data, pos)
        shared[p] = mapped(p)
    out = bytearray(data)
    changed = 0
    for t, b in boxes:
        first, count = t.descriptors[1]
        touched = False
        for pos in range(first, first + 12 * count, 12):
            p = struct.unpack_from("<3f", data, pos)
            if p in shared:
                target = shared[p]
            elif any(
                abs(p[j] - z) < 1e-7 and abs(math.hypot(*(p[k] - center[k] for k in uv)) - r) < 1e-7
                for z, r in ((old.start, old.rim), (old.end, old.radius))
            ):
                target = mapped(p)
            else:
                continue
            struct.pack_into("<3f", out, pos, *target)
            touched = True
        if not touched:
            continue
        changed += 1
        lo, hi = list(b[6:9]), list(b[3:6])
        if t.start == selected.start:
            put(out, t.end + 12, *new.bounds())
        elif near(lo[j], old.start) and near(hi[j], old.start):
            if all(near(lo[k], center[k] - old.rim) and near(hi[k], center[k] + old.rim) for k in uv):
                for k in uv:
                    lo[k], hi[k] = center[k] - new.rim, center[k] + new.rim
                put(out, t.end + 12, *nd.bounds(lo, hi))
        else:
            check(near(lo[j], old.end) or near(hi[j], old.end), "相邻柱面与倒角不一致。")
            if near(lo[j], old.end):
                lo[j] = new.end
            if near(hi[j], old.end):
                hi[j] = new.end
            check(hi[j] > lo[j] + 1.0e-6)
            put(out, t.end + 12, *nd.bounds(lo, hi))
    check(changed == 3, "倒角两侧的端面或柱面未更新。")
    return bytes(out)


def compare(before, after, volume, area, nodes, config):
    if not any(q.name == "BLENDED_EDGE" for q in nodes.values()):
        return body.compare(before, after, volume, area, precise=True)
    sys.path.insert(0, str(nd.TOOLS / "sld2step"))
    from NativeBlend import properties

    a, pa = properties(before)
    b, pb = properties(after)
    # No spline or original blend is written back. Use the measured change
    # in the two solids while retaining the file's absolute mass baseline.
    records = list(body.properties(config))
    check(len(records) == 1)
    _, _, v, s, _, _ = records[0]
    check(
        math.isclose(v * 1e9, a["volume_mm3"], rel_tol=0.001)
        and math.isclose(s * 1e6, a["area_mm2"], rel_tol=0.001),
        "支撑曲面复原误差过大。",
    )
    return body.verify(a, pa, b, pb, volume, area)


def change(s, raw, fields, history, source):
    options, lookup = inspect(s, history, source)
    check(set(fields) <= options.keys())
    x = bytearray(geom.transmit(s[nd.BODY], 0))
    f = bytearray(s[nd.FEATURES])
    volume = area = 0.0
    edits = []
    applied = []
    for key, newval in fields.items():
        param, items, positions, dim = options[key]
        value = newval / 1000
        if near(dim["value"], value):
            continue
        check(0.00001 < value < dim["value"] * 3)
        for pos, sign in positions:
            check(near(doubles(f, pos, 1)[0], dim["value"] * sign))
            put(f, pos, value * sign)
        dim["value"] = value
        for old in items:
            new = replace(old, depth=value)
            check(new.rim > 1.0e-5)
            old.patch(x, lookup, new)
            v0, a0 = old.material_change()
            v1, a1 = new.material_change()
            volume += v1 - v0
            area += a1 - a0
            edits.append(old)
            applied.append(new)
    check(edits)
    block = body.encode(s[nd.BODY], x)
    props = compare(s[nd.BODY], block, volume, area, lookup, s[nd.CONFIG])
    signature = bores.signature([b for t, b in prism.table_boxes(s[nd.DISPLAY])])
    before = Chamfer([], doubles(s[nd.LW], 4, 10), signature, corners=tuple(edits))
    after = replace(before, corners=tuple(applied))
    mesh = before.reshape(s[nd.DISPLAY], after)
    updated = nd.rewrite(
        raw,
        {nd.BODY: block, nd.FEATURES: f, nd.DISPLAY: mesh, nd.CONFIG: body.mass_delta(s[nd.CONFIG], [props])},
    )
    return before, after, updated, history
