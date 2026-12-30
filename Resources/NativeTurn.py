"""Recover the circular envelope and a coaxial relief of a revolved bore."""

import math
from dataclasses import dataclass, replace
import NativeBodyEdit as body
import NativeBores as bores
import NativeDepth as nd
import NativeExtruded as prism
import NativeGeometry as geom
import NativeRadial as radial
from NativeDepth import near, similar, check, put, doubles
from NativeDimensions import expect
from SWProfile import walk_numbers


@dataclass
class Turn:
    field: dict
    sketch: dict
    dim: dict
    cuts: list
    positions: tuple = ()
    shoulder: dict = None
    witness: tuple = ()


def distance(data, start, stop, d):
    name = d["name"].encode("utf-16le")
    token = b"\xff\xfe\xff" + bytes([len(name) // 2]) + name
    value = d["value"]
    hits = [
        i + len(token) + 22
        for i in range(start, stop - len(token) - 30)
        if data.startswith(token, i)
        and data[i + len(token) + 8 : i + len(token) + 12] == b"\xff" * 4
        and data[i + len(token) + 16 : i + len(token) + 20] == b"\xff\xfe\xff\0"
        and near(doubles(data, i + len(token) + 22, 1)[0], value)
    ]
    check(len(hits) == 1)
    matches = []
    for i in walk_numbers(data, value):
        if hits[0] >= i or i + 116 >= stop:
            continue
        if not near(doubles(data, i + 24, 1)[0], value):
            continue
        ref = [i, i + 24]
        for delta in (66, 88):
            if near(doubles(data, i + delta, 1)[0], value) and near(
                doubles(data, i + delta + 16, 1)[0], value
            ):
                ref.extend([i + delta, i + delta + 16])
        if len(ref) == 4:
            matches.append(tuple([hits[0]] + ref))
    check(len(matches) == 1)
    return matches[0]


def descriptor(s, history, source):
    xt = geom.transmit(s[nd.BODY], 0)
    nodes = geom.parse(xt)
    check(sum(q.name == "BODY" for q in nodes) == 1)
    env = doubles(s[nd.LW], 4, 10)
    boxes = [q for t, q in prism.table_boxes(s[nd.DISPLAY])]
    f = s[nd.FEATURES]
    available = list(radial.bands(xt, nodes, boxes, env, allow_envelope=True))
    lookup = {r["number"]: r for r in history}
    sk = next((q for q in history if q.get("curves")), None)
    check(sk)
    check(sk.get("plane") and sk["state"] == "active")
    operation = lookup[source.owner(sk["number"])]
    check(operation["state"] != "suppressed")
    a = bores.feature_start(f, sk)
    b = bores.feature_start(f, operation)
    if len(available) == 1:
        wall, r = available[0]
        j = wall.axis
        uv = [i for i in range(3) if i != j]
        check(
            wall.outer
            and wall.cap_change == 1
            and all(near(env[i + 3], wall.center[i] + r) and near(env[i + 6], wall.center[i] - r) for i in uv)
        )
        check(operation["type"] == "moExtrusion_c")
        (d,) = [
            d
            for d in sk["dimensions"]
            if d.get("kind") == "diameter" and d.get("role") == "driving" and near(d["value"], 2 * r)
        ]
        at, anchor = bores.driver(f, a, b, d)
        group = radial.circle_group(f, sk, d, a, at, available, [])
        check(len(group) == 1)
        field = bores.field("ER" + sk["number"] + d["name"], sk, d["name"], "外圆直径", 2000 * r)
        return Turn(field, sk, d, [bores.Cut(field, group, at, anchor, r, r * 2)])
    check(len(available) == 3 and operation["type"] == "moRevolution_c")
    check(all(similar(p, q) for p, q in zip(sk["plane"], [(0, 0, 0), (1, 0, 0), (0, 1, 0)])))
    check(all(not w.outer and w.axis == 0 and similar(w.center[1:], (0, 0)) for w, r in available))
    (left, r), (center, shoulder), (right, r1) = sorted(available, key=lambda item: item[0].start)
    check(near(r, r1) and shoulder > r and near(left.end, center.start) and near(right.start, center.end))
    check(center.cap_change == 1 and left.cap_change == right.cap_change == -1)
    (diameter,) = [
        d
        for d in sk["dimensions"]
        if d.get("kind") == "double distance" and near(d["value"], 2 * r) and d["role"] == "driving"
    ]
    (depth,) = [
        d
        for d in sk["dimensions"]
        if d.get("kind") == "distance" and near(d["value"], shoulder - r) and d["role"] == "driving"
    ]
    at, anchor = bores.driver(f, a, b, diameter)
    distances = distance(f, a, b, depth)
    fields = []
    for radius, levels in [
        (r, (left.start, left.end, right.start, right.end)),
        (shoulder, (center.start, center.end)),
    ]:
        corners = [p for p in sk["corners"] if near(p[1], radius)]
        check(len(corners) == 2 * len(levels))
        matches = [
            i
            for i in walk_numbers(f, radius)
            if a < i < b and any(near(doubles(f, i - 8, 1)[0], x) for x in levels)
        ]
        check(len([p for p in matches if p < at]) == len(levels))
        fields.append(tuple(matches))
    check(near(doubles(f, anchor + 48, 1)[0], -r))
    field = bores.field("ER" + sk["number"] + diameter["name"], sk, diameter["name"], "内孔直径", 2000 * r)
    tool = bores.field(
        "ER" + sk["number"] + depth["name"], sk, depth["name"], "退刀槽深度", 1000 * (shoulder - r)
    )
    cuts = [
        bores.Cut(field, [left, right], at, anchor, r, r * 2),
        bores.Cut(tool, [center], 0, 0, shoulder, shoulder * 2),
    ]
    return Turn(field, sk, diameter, cuts, tuple(fields), depth, distances)


def change(s, raw, fields, history, source):
    desc = descriptor(s, history, source)
    cuts = desc.cuts
    check(set(fields) <= {c.param["key"] for c in cuts})
    env = doubles(s[nd.LW], 4, 10)
    signature = bores.signature([q for t, q in prism.table_boxes(s[nd.DISPLAY])])
    base = bores.Perforated(cuts, env, signature)
    data = s[nd.BODY]
    x = bytearray(geom.transmit(data, 0))
    old = cuts[0]
    r = old.radius
    new = fields.get(old.param["key"], old.param["mm"]) / 2000
    check(0.5 * r < new < 1.5 * r)
    desc.dim["value"] = 2 * new
    after = replace(base, cuts=[replace(old, radius=new)])
    if not desc.positions:
        f, volume, area = bores.revise(s, x, base, after)
        area *= 1e-6
        (wall,) = old.holes
        hi = list(env[3:6])
        lo = list(env[6:9])
        for i in range(3):
            if i != wall.axis:
                hi[i] = wall.center[i] + new
                lo[i] = wall.center[i] - new
        after.envelope = nd.bounds(lo, hi)
        desc.sketch["circles"] = [
            (idx, a, b, new if near(siz, r) and similar((a, b), wall.uv) else siz)
            for idx, a, b, siz in desc.sketch["circles"]
        ]
    else:
        other = cuts[1]
        depth = fields.get(other.param["key"], other.param["mm"]) / 1000
        check(1.0e-5 < depth < other.radius / 2)
        after.cuts.append(replace(other, radius=new + depth))
        f = bytearray(s[nd.FEATURES])
        p = old.dimension
        expect(f, (old.driving, p, p + 258), r * 2, new * 2)
        for rel in (234, 300, 316, 322, 338):
            if near(doubles(f, p + rel, 1)[0], r * 2):
                put(f, p + rel, new * 2)
        expect(f, (p + 48,), -r, -new)
        expect(f, desc.witness, desc.shoulder["value"], depth)
        desc.shoulder["value"] = depth
        volume = area = 0.0
        corners = desc.sketch["corners"]
        for orig, dst, positions in zip(base.cuts, after.cuts, desc.positions, strict=True):
            expect(f, positions, orig.radius, dst.radius)
            for h in orig.holes:
                expect_be(x, h.offsets, orig.radius, dst.radius)
                volume += math.pi * (orig.radius**2 - dst.radius**2) * (h.end - h.start)
                area += (
                    math.tau
                    * (dst.radius - orig.radius)
                    * ((h.end - h.start) + h.cap_change * (dst.radius + orig.radius))
                )
        desc.sketch["corners"] = [
            (x0, new if near(y, r) else new + depth if near(y, other.radius) else y) for x0, y in corners
        ]
    check(not all(near(a.radius, b.radius) for a, b in zip(base.cuts, after.cuts)))
    updated = body.encode(data, x)
    props = body.compare(data, updated, volume, area, precise=True)
    mesh = bores.reshape(s[nd.DISPLAY], base, after)
    patch = {
        nd.BODY: updated,
        nd.FEATURES: f,
        nd.DISPLAY: mesh,
        nd.CONFIG: body.mass_delta(s[nd.CONFIG], [props]),
    }
    prism.header_edits(raw, env, after.envelope, patch)
    result = nd.rewrite(raw, patch)
    return base, after, result, history


def expect_be(x, positions, before, after):
    for pos in positions:
        check(near(doubles(x, pos, 1, ">")[0], before))
        put(x, pos, after, endian=">")
