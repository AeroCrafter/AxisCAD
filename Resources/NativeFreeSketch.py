"""Change original profile points that have no active downstream feature."""

import math
from dataclasses import dataclass
import NativeBores as bores
import NativeDepth as nd
import NativeGeometry as geom
from NativeDepth import check, near, similar, doubles
from NativeDimensions import circle_point, expect


@dataclass
class Profile(bores.Perforated):
    sketch_only = True


def edit(s, history, source, updates=None):
    sketches = [r for r in history if r.get("curves")]
    check(len(sketches) == 1 and sketches[0]["state"] == "active")
    sk = sketches[0]
    check(any(r["type"] == "moMBimport_c" for r in history))
    check(not any(q.name == "BODY" for q in geom.parse(geom.transmit(s[nd.BODY], 0))))
    refs = source.sketches.get(sk["number"], set())
    consumers = [r for r in history if r["number"] in refs]
    check(len(consumers) == len(refs) and all(r["state"] == "suppressed" for r in consumers))
    f = bytearray(s[nd.FEATURES])
    j = history.index(sk)
    a = bores.feature_start(f, sk)
    b = bores.feature_start(f, history[j + 1]) if j + 1 < len(history) else len(f)
    check(0 < b - a < 64000)
    key = "EQ" + sk["number"]
    fields = []
    changes = updates or {}
    if sk.get("corners"):
        pts = sk["corners"]
        check(
            len(pts) == 8
            and sk["curves"] == 6
            and not sk["dimensions"]
            and sk["relations"] == 7
            and len(consumers) == 1
            and consumers[0]["type"] == "moICE_c"
        )
        size = [max(pt[j] for pt in pts) for j in (0, 1)]
        check(
            min(size) > 1e-6
            and all(
                sum(similar(pt, (x, y)) for pt in pts) == 2
                for x in (size[0], -size[0])
                for y in (size[1], -size[1])
            )
        )
        check(all((near(x, u) != near(y, v)) for (x, y), (u, v) in zip(pts[::2], pts[1::2])))
        note = "原草图未标宽高，直接调整四个顶点。切除已压缩，保持实体不变。"
        points = [
            i
            for i in range(a + 2, b - 16)
            if f[i - 2 : i] == b"\x1e\0" and any(similar(doubles(f, i, 2), p) for p in pts)
        ]
        check(len(points) == 4 and all(sum(similar(doubles(f, i, 2), p) for i in points) == 1 for p in pts))
        new = []
        for j, title in enumerate(("矩形宽度", "矩形高度")):
            name = ("width", "height")[j]
            field = dict(bores.field(key + name, sk, name, title, size[j] * 2000), measured=True, note=note)
            fields.append(field)
            val = changes[field["key"]] / 2000 if field["key"] in changes else size[j]
            new.append(val)
            if val != size[j]:
                for pos in points:
                    prev = doubles(f, pos + 8 * j, 1)[0]
                    expect(f, (pos + 8 * j,), prev, math.copysign(val, prev))
        if updates:
            sk["corners"] = [(math.copysign(new[0], x), math.copysign(new[1], y)) for x, y in pts]
    else:
        circles = sk.get("circles", [])
        check(
            not consumers
            and len(circles) == sk["curves"] == 2
            and len(sk.get("equal", [])) == sk["relations"] == 1
        )
        dims = [
            d
            for d in sk["dimensions"]
            if d.get("kind") == "diameter" and d.get("role") == "driving" and d["unit"] == "m"
        ]
        check(len(dims) == 1)
        dim = dims[0]
        val = dim["value"]
        field = dict(
            bores.field(key + dim["name"], sk, dim["name"], "等径圆直径", val * 1000),
            note="修改原草图中的两个等径圆。没有实体特征引用此草图。",
        )
        fields.append(field)
        new = changes[field["key"]] / 1000 if field["key"] in changes else val
        pos, anchor = bores.driver(f, a, b, dim)
        # The same dimension can carry a value for each drawing context.
        # Follow only its contiguous, typed value table, before the next
        # dimension descriptor. Never replace an unrelated equal length.
        offsets = [pos, anchor, anchor + 258, anchor + 322, anchor + 338]
        for i in range(pos + 143, anchor, 143):
            if (
                f[i - 40 : i - 30] != f[pos - 40 : pos - 30]
                or f[i - 22 : i] != f[pos - 22 : pos]
                or not near(doubles(f, i, 1)[0], val)
            ):
                break
            offsets.append(i)
        for _, x, y, r in circles:
            check(near(2 * r, val))
            hits = [
                i
                for i in range(a + 2, pos - 16)
                if f[i - 2 : i] == b"\x1e\0" and near(math.dist(doubles(f, i, 2), (x, y)), r)
            ]
            check(len(hits) == 1)
            if updates:
                circle_point(f, hits[0], x, y, r, x, y, new / 2)
        expect(f, offsets, val, new)
        if updates:
            dim["value"] = new
            sk["circles"] = [(idx, x, y, new / 2) for idx, x, y, r in circles]
    if updates is None:
        return fields
    check(updates and set(updates) <= {p["key"] for p in fields} and f != s[nd.FEATURES])
    return f


def change(s, raw, fields, history, source):
    f = edit(s, history, source, fields)
    shape = Profile([], doubles(s[nd.LW], 4, 10), ())
    result = nd.rewrite(raw, {nd.FEATURES: f})
    return shape, shape, result, history
