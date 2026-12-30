"""Rebuild a symmetric open notch and its two tangent quarter rounds."""

from collections import Counter
from dataclasses import dataclass, replace
import math
import struct

import NativeBodyEdit as body
import NativeBores as bores
import NativeDepth as nd
import NativeExtruded as prism
import NativeGeometry as geom
from NativeDepth import check, near, similar, put, doubles
from NativeDimensions import expect
from NativeShell import boundary, same
from NativeOptics import col
from NativeTurn import distance
from SWMotion import vector


@dataclass(frozen=True)
class Notch:
    half: float
    height: float
    radius: float
    top: float
    lo: float
    hi: float

    @property
    def bottom(self):
        return self.top - self.height

    @property
    def x(self):
        return self.half - self.radius

    @property
    def z(self):
        return self.bottom + self.radius

    def valid(self):
        check(
            self.hi - self.lo > 1e-6
            and self.x > 1e-5
            and self.radius > 1e-5
            and self.height - self.radius > 1e-5,
            "圆角必须小于开口半宽和槽深。",
        )

    def measures(self):
        removed = 2 * self.half * self.height - (2 - math.pi / 2) * self.radius**2
        length = 2 * self.height + (math.pi - 4) * self.radius
        wall = self.hi - self.lo
        return -removed * wall, length * wall - 2 * removed

    def corners(self):
        return [
            (sign * x, y, z)
            for sign in (-1, 1)
            for y in (self.lo, self.hi)
            for x, z in ((self.half, self.top), (self.half, self.z), (self.x, self.bottom))
        ]

    def boxes(self):
        def box(a, b, c, d):
            return nd.bounds((a, self.lo, c), (b, self.hi, d))

        return [
            box(-self.half, -self.half, self.z, self.top),
            box(self.half, self.half, self.z, self.top),
            box(-self.x, self.x, self.bottom, self.bottom),
            box(-self.half, -self.x, self.bottom, self.z),
            box(self.x, self.half, self.bottom, self.z),
        ]

    def mesh_point(self, p, new):
        x, y, z = p
        a = abs(x)
        sign = 1 if x >= 0 else -1
        tol = 4e-8
        if not self.lo - tol <= y <= self.hi + tol:
            return None
        if abs(a - self.half) < tol and self.z - tol <= z <= self.top + tol:
            return (sign * new.half, y, new.z + (z - self.z) * (new.top - new.z) / (self.top - self.z))
        if abs(z - self.bottom) < tol and a <= self.x + tol:
            return (x * new.x / self.x, y, new.bottom)
        if (
            a >= self.x - tol
            and z <= self.z + tol
            and abs(math.hypot(a - self.x, z - self.z) - self.radius) < tol
        ):
            k = new.radius / self.radius
            return (sign * (new.x + (a - self.x) * k), y, new.z + (z - self.z) * k)
        return None


@dataclass
class Relief(bores.Perforated):
    notch: Notch = None

    def reshape(self, data, after):
        from NativeStrips import planar

        out = bytearray(data)
        old, new = self.notch, after.notch
        boxes = old.boxes()
        seen = set()
        neighbors = []
        corners = set()
        for t, box in prism.table_boxes(data):
            if (
                box[5] < old.bottom - 1e-7
                or box[8] > old.top + 1e-7
                or box[4] < old.lo - 1e-7
                or box[7] > old.hi + 1e-7
                or box[3] < -old.half - 1e-7
                or box[6] > old.half + 1e-7
            ):
                continue
            ix = [j for j, b in enumerate(boxes) if same(b[3:9], box[3:9])]
            start, n = t.descriptors[1]
            count = 0
            for pos in range(start, start + 12 * n, 12):
                p = struct.unpack_from("<3f", data, pos)
                q = old.mesh_point(p, new)
                if q is None:
                    continue
                # On a surrounding planar face, only the two cut boundary
                # curves, not a tessellation point in the interior, can move.
                if not ix:
                    check(min(abs(p[1] - old.lo), abs(p[1] - old.hi)) < 1e-7)
                for j, corner in enumerate(old.corners()):
                    if same(p, corner, 1e-7):
                        q = new.corners()[j]
                        corners.add(j)
                        break
                struct.pack_into("<3f", out, pos, *q)
                count += 1
            if ix:
                j = ix[0]
                check(j not in seen and n == count and n >= 4)
                seen.add(j)
                put(out, t.end + 12, *new.boxes()[j])
            elif count:
                neighbors.append(t)
                # End of the two top strips can extend as the opening shrinks.
                if near(box[6], old.half) or near(box[3], -old.half):
                    lo, hi = list(box[6:9]), list(box[3:6])
                    if near(lo[0], old.half):
                        lo[0] = new.half
                    else:
                        hi[0] = -new.half
                    check(lo[0] < hi[0])
                    put(out, t.end + 12, *nd.bounds(lo, hi))
                else:
                    check(
                        box[6] < -max(new.half, old.half)
                        and box[3] > max(new.half, old.half)
                        and box[8] < min(new.bottom, old.bottom)
                    )
        check(len(seen) == 5 and len(corners) == 12, "装配中未找到完整的开口与圆角。")
        return planar(data, out, neighbors)


def profile(history, source, xt):
    active = [r for r in history if r["state"] == "active"]
    check(len(active) >= 3)
    sk, cut, fillet = active[-3:]
    check(sk["type"] == "moProfileFeature_c" and cut["type"] == "moICE_c" and fillet["type"] == "Fillet_c")
    check(
        source.owner(sk["number"]) == cut["number"] and sk.get("plane") and len(sk.get("corners", [])) == 8
    )
    origin, right, up = sk["plane"]
    check(
        similar(right, (1, 0, 0)) and similar(up, (0, 0, 1)) and near(origin[0], 0) and near(origin[2], 0)
    )
    w = max(x for x, y in sk["corners"])
    top = max(y for x, y in sk["corners"])
    h = top - min(y for x, y in sk["corners"])
    check(all(sum(similar(p, (x, y)) for p in sk["corners"]) == 2 for x in (-w, w) for y in (top, top - h)))
    check(len(sk["dimensions"]) == 2 and len(fillet["dimensions"]) == 1)
    width, height = sk["dimensions"]
    radius = fillet["dimensions"][0]
    check(all(d.get("kind") == "distance" and d.get("role") == "driving" for d in (width, height)))
    check(
        all(d["unit"] == "m" for d in (width, height, radius))
        and near(w, width["value"])
        and near(h, height["value"])
    )
    u = {q.index: q for q in geom.parse(xt)}
    entities = {}
    check(sum(q.name == "BODY" for q in u.values()) == 1)
    for q in u.values():
        if q.name != "FACE":
            continue
        owners = source.faces[q.index]
        if owners not in ({cut["number"]}, {fillet["number"]}):
            continue
        surf = u[q.values["surface"]]
        check(surf.name == ("PLANE" if cut["number"] in owners else "CYLINDER"))
        entities[surf.index] = surf
        loops = list(boundary(u, q))
        check(len(loops) == 1 and len(loops[0]) == 4)
        for pt, curve in loops[0]:
            entities[pt.index] = pt
            entities[curve.index] = curve
    kinds = Counter(q.name for q in entities.values())
    check(kinds == dict(PLANE=3, CYLINDER=2, POINT=12, CIRCLE=4, LINE=12))
    points = [q.values["pvec"] for q in entities.values() if q.name == "POINT"]
    item = Notch(w, h, radius["value"], top, origin[1], max(p[1] for p in points))
    item.valid()
    check(all(sum(same(p, q) for q in points) == 1 for p in item.corners()))
    for q in entities.values():
        if q.name not in {"CIRCLE", "CYLINDER"}:
            continue
        p = q.values.get("pvec", q.values.get("centre"))
        axis = q.values.get("axis", q.values.get("normal"))
        check(
            near(abs(p[0]), item.x)
            and near(p[2], item.z)
            and near(abs(axis[1]), 1)
            and near(q.values["radius"], item.radius)
        )
    fields = [
        bores.field("EF" + row["number"] + dim["name"], row, dim["name"], title, 1000 * dim["value"])
        for row, dim, title in [
            (sk, width, "开口半宽"),
            (sk, height, "开口深度"),
            (fillet, radius, "两侧圆角半径"),
        ]
    ]
    return item, fields, entities, (sk, cut, fillet)


def update_features(data, rows, old, new):
    sk, cut, fillet = rows
    width, height = sk["dimensions"]
    r = fillet["dimensions"][0]
    a, b, c = [bores.feature_start(data, row) for row in rows]
    w = distance(data, a, b, width)
    positive = col(data, a, b, old.half, 7, before=2)
    negative = col(data, a, b, -old.half, 8, before=2)
    check(set(w) <= set(positive))
    for i in negative + [i for i in positive if i not in w]:
        check(any(near(doubles(data, i + 8, 1)[0], z) for z in (old.top, old.bottom)))
    floor = col(data, a, b, old.bottom, 6)
    check(all(i - 8 in negative + positive or near(doubles(data, i - 8, 1)[0], 0) for i in floor))
    depth = col(data, a, b, old.height, 3)
    name = height["name"].encode("utf-16le")
    check(data[depth[0] - 22 - len(name) : depth[0] - 22] == name and depth[2] - depth[1] == 24)
    at, anchor = bores.driver(data, c, len(data), r)
    radii = col(data, c, len(data), old.radius, 8)
    check(radii[:6] == [at, anchor, anchor + 234, anchor + 258, anchor + 714, anchor + 730])
    check(all(data[pos + 8 : pos + 13] == b"\xa0\x81/\x80\x02" for pos in radii[6:]))
    check(
        similar(doubles(data, at + 31, 6), (old.x, old.hi, old.z) * 2)
        and similar(doubles(data, at + 180, 3), (-old.x, old.z, -old.hi))
    )
    f = bytearray(data)
    expect(f, positive, old.half, new.half)
    expect(f, negative, -old.half, -new.half)
    expect(f, floor, old.bottom, new.bottom)
    expect(f, depth, old.height, new.height)
    expect(f, radii, old.radius, new.radius)
    put(f, at + 31, *((new.x, new.hi, new.z) * 2))
    put(f, at + 180, -new.x, new.z, -new.hi)
    width["value"], height["value"], r["value"] = new.half, new.height, new.radius
    sk["corners"] = [
        (math.copysign(new.half, x), new.top if near(y, old.top) else new.bottom) for x, y in sk["corners"]
    ]
    return f


def rebuild(xt, entities, old, new):
    for q in entities.values():
        off = {"CIRCLE": 80, "CYLINDER": 80, "POINT": 24, "PLANE": 72, "LINE": 48}[q.name]
        p = q.values.get("pvec", q.values.get("centre"))
        x, y, z = p
        check(near(abs(x), old.x) or near(abs(x), old.half))
        x = math.copysign(new.x if near(abs(x), old.x) else new.half, x)
        if near(z, old.bottom):
            z = new.bottom
        elif near(z, old.z):
            z = new.z
        else:
            check(near(z, old.top))
        prism.write_node(xt, q, off, p, (x, y, z))
        if q.name in ("CIRCLE", "CYLINDER"):
            prism.write_node(xt, q, 8 if q.name == "CIRCLE" else 32, [q.values["radius"]], [new.radius])


def edit(s, history, source, fields=None):
    xt = bytearray(geom.transmit(s[nd.BODY], 0))
    old, params, entities, rows = profile(history, source, xt)
    keys = [q["key"] for q in params]
    if fields is None:
        probe = [dict(row, dimensions=[dict(d) for d in row["dimensions"]]) for row in rows]
        update_features(s[nd.FEATURES], probe, old, old)
        return params
    check(set(fields) <= set(keys))
    values = [fields.get(p["key"], p["mm"]) * 0.001 for p in params]
    new = replace(old, half=values[0], height=values[1], radius=values[2])
    new.valid()
    check(not similar(values, (old.half, old.height, old.radius)), "尺寸没有变化。")
    f = update_features(s[nd.FEATURES], rows, old, new)
    rebuild(xt, entities, old, new)
    data = body.encode(s[nd.BODY], xt)
    dv, da = vector(new.measures(), old.measures())
    report = body.compare(s[nd.BODY], data, dv, da, precise=True)
    before = Relief(
        [],
        doubles(s[nd.LW], 4, 10),
        bores.signature([q for t, q in prism.table_boxes(s[nd.DISPLAY])]),
        notch=old,
    )
    after = replace(before, notch=new)
    display = before.reshape(s[nd.DISPLAY], after)
    edits = {
        nd.FEATURES: f,
        nd.BODY: data,
        nd.DISPLAY: display,
        nd.CONFIG: body.mass_delta(s[nd.CONFIG], [report]),
    }
    return before, after, edits


def change(s, raw, fields, history, source):
    before, after, edits = edit(s, history, source, fields)
    return before, after, nd.rewrite(raw, edits), history
