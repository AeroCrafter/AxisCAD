"""Change the original depth of a blind, plane-ended native operation.

Find the feature from the end face, and the support plane from the consumed
sketch. Every affected boundary curve must belong to a straight wall. The
same trimmed plane is identified again in the original assembly display.
"""

import math
import re
import struct
from dataclasses import dataclass, replace

import NativeBodyEdit as body
import NativeBores as bores
import NativeDepth as nd
import NativeExtruded as prism
import NativeGeometry as geom
import NativeMidpoint as midpoint
from NativeDepth import check, similar, near, doubles, put
from NativeRecognition import walk


@dataclass
class End:
    face: int
    creator: str
    coord: float
    outward: int
    direction: int
    entities: tuple
    rims: tuple
    support: float

    @property
    def cut(self):
        return self.outward * self.direction < 0


@dataclass
class Depth:
    param: dict
    at: tuple
    value: float
    axis: int
    ends: tuple
    support: str
    midpoint: tuple = ()


@dataclass
class Part(bores.Perforated):
    operations: tuple = ()
    config: int = 0
    cross: tuple = ()

    def displacement(self, after, local, axis, kind):
        """Track a plane along its normal and a cross bore on the centre line."""
        shift = [0.0, 0.0, 0.0]
        for op, new in zip(self.operations, after.operations, strict=True):
            j = op.axis
            delta = new.value - op.value
            if kind == "concentric":
                if op.midpoint and abs(axis[j]) < 1e-7:
                    check(abs(local[j] - op.value / 2) < 1e-7, "同心配合未对准横向孔的原中心。")
                    shift[j] += delta / 2
                continue
            if kind in ("coincident", "distance") and abs(abs(axis[j]) - 1) < 1e-7:
                matches = [end for end in op.ends if abs(local[j] - end.coord) < 1e-7]
                check(len(matches) <= 1)
                if matches:
                    shift[j] += delta * matches[0].direction
        return tuple(shift)

    def reshape(self, data, after):
        for a, b in zip(self.operations, after.operations, strict=True):
            if not near(a.value, b.value):
                data = redraw(data, a, b.value - a.value)
        if self.cross:
            old, new = self.cross
            op = after.operations[0]
            if not near(midpoint.cached_height(prism.table_boxes(data), op), op.value):
                data = redraw(data, op, 0.0)
            data = midpoint.resize_mesh(data, op.value, op.midpoint[0].half, old, new)
        return data


def parameter(data, record, dim):
    """Locate one length parameter and its two signed extension witnesses."""
    start = bores.feature_start(data, record)
    end = min(len(data), start + 64000)
    name = dim["name"].encode("utf-16le")
    check(0 < len(name) < 510 and dim["unit"] == "m")
    token = b"\xff\xfe\xff" + bytes([len(name) // 2]) + name
    val = dim["value"]
    matches = []
    for hit in re.finditer(re.escape(token), data[start:end]):
        at = start + hit.end() + 22
        if (
            at + 650 > len(data)
            or data[at - 14 : at - 10] != b"\xff" * 4
            or data[at - 6 : at - 2] != b"\xff\xfe\xff\0"
        ):
            continue
        if not near(doubles(data, at, 1)[0], val):
            continue
        ix = {at: 1}
        for step in (397, 389):
            a, b = (doubles(data, at + step + i, 1)[0] for i in (0, 24))
            if near(a, b) and near(abs(a), val):
                ix[at + step] = ix[at + step + 24] = 1 if a > 0 else -1
                break
        else:
            continue
        if not all(near(doubles(data, at + i, 1)[0], val) for i in (559, 583)):
            continue
        ix[at + 559] = ix[at + 583] = 1
        for step in (63, 71):
            v = doubles(data, at + step, 1)[0]
            if near(abs(v), val):
                ix[at + step] = 1 if v > 0 else -1
        if similar(doubles(data, at + 625, 3), (val, 0.0, val)):
            ix[at + 625] = ix[at + 641] = 1
        matches.append(tuple(sorted(ix.items())))
    check(matches, "无法验证拉伸深度的数值和标注。")
    return matches[0]


def cap(lookup, item, creator, j, origin):
    face = item.values
    plane = lookup[face["surface"]]
    d = plane.values
    check(plane.name == "PLANE" and near(abs(d["normal"][j]), 1) and not face["next_on_surface"])
    coord = d["pvec"][j]
    outward = round(d["normal"][j]) * (1 if d["sense"] == face["sense"] else -1)
    entities = {plane.index}
    rims = []
    for loop in walk(lookup, face["loop"], "next"):
        ring = list(walk(lookup, loop["halfedge"], "forward"))
        check(ring)
        for half in ring:
            other = lookup[half["other"]].values
            side = lookup[lookup[other["loop"]].values["face"]]
            wall = lookup[side.values["surface"]]
            check(
                (wall.name == "PLANE" and near(wall.values["normal"][j], 0.0))
                or (wall.name == "CYLINDER" and near(abs(wall.values["axis"][j]), 1))
            )
            curve = lookup[lookup[half["edge"]].values["curve"]]
            check(not half["curve"] and not other["curve"])
            values = curve.values
            if curve.name == "CIRCLE":
                check(
                    wall.name == "CYLINDER"
                    and near(abs(values["normal"][j]), 1)
                    and near(values["centre"][j], coord)
                    and near(values["radius"], wall.values["radius"])
                )
                if len(ring) == 1:
                    check(not half["vertex"])
                    rims.append((tuple(values["centre"]), values["radius"]))
            else:
                check(
                    curve.name == "LINE"
                    and near(values["direction"][j], 0.0)
                    and near(values["pvec"][j], coord)
                )
            entities.add(curve.index)
            if half["vertex"]:
                p = lookup[lookup[half["vertex"]].values["point"]]
                check(near(p.values["pvec"][j], coord))
                entities.add(p.index)
    check(len(entities) > 1)
    return End(
        item.index,
        creator,
        coord,
        outward,
        1 if coord > origin else -1,
        tuple(sorted(entities)),
        tuple(rims),
        origin,
    )


def mirror(lookup, owners, end, j, history):
    ids = {r["number"] for r in history if r["type"] == "moMirrorPattern_c" and r["state"] == "active"}
    if not ids:
        return ()
    opposite = []
    for obj in lookup.values():
        if obj.name != "FACE" or not ids.intersection(owners.faces.get(obj.index, ())):
            continue
        try:
            q = cap(lookup, obj, next(iter(ids.intersection(owners.faces[obj.index]))), j, -end.support)
            check(q.outward == -end.outward and near(q.coord, -end.coord) and q.direction == -end.direction)
            check(len(q.rims) == len(end.rims) == 2)
            for (a, b), (u, v) in zip(
                sorted(q.rims, key=lambda x: x[1]), sorted(end.rims, key=lambda x: x[1])
            ):
                check(near(b, v) and all(near(a[k], u[k]) for k in range(3) if k != j))
            opposite.append(q)
        except (KeyError, IndexError, ValueError, StopIteration):
            continue
    check(len(opposite) == 1)
    return tuple(opposite)


def options(s, history, source):
    check(len({q["config"] for q in history}) == 1 and source.index == 0)
    x = geom.transmit(s[nd.BODY], 0)
    nodes = geom.parse(x)
    check(sum(q.name == "BODY" for q in nodes) == 1)
    lookup = {q.index: q for q in nodes}
    by_id = {q["number"]: q for q in history}
    result = {}
    for num, uses in source.sketches.items():
        if len(uses) != 1:
            continue
        use = next(iter(uses))
        if source.extrusions.get(use) != "blind" or num not in by_id or use not in by_id:
            continue
        sketch, ft = by_id[num], by_id[use]
        if sketch["state"] != "active" or ft["state"] == "suppressed" or not sketch.get("plane"):
            continue
        try:
            base, u, v = sketch["plane"]
            j = next(i for i in range(3) if near(u[i], 0.0) and near(v[i], 0.0))
            dim = next(d for d in ft["dimensions"] if d["name"] == "D1" and d["unit"] == "m")
            value = dim["value"]
            check(0.00001 < value < 2)
            ends = []
            for index, creators in source.faces.items():
                if use not in creators or index not in lookup:
                    continue
                obj = lookup[index]
                if obj.name != "FACE":
                    continue
                surf = lookup[obj.values["surface"]]
                if (
                    surf.name != "PLANE"
                    or not near(abs(surf.values["normal"][j]), 1.0)
                    or not near(abs(surf.values["pvec"][j] - base[j]), value)
                ):
                    continue
                ends.append(cap(lookup, obj, use, j, base[j]))
            check(len(ends) == 1)
            end = ends[0]
            matching = (end,) + mirror(lookup, source, end, j, history)
            label = "切除深度" if end.cut else "拉伸深度"
            if end.cut and len(end.rims) == 2:
                label = "双面环槽深度" if len(matching) == 2 else "环槽深度"
            key = "E" + use + dim["name"]
            places = parameter(s[nd.FEATURES], ft, dim)
            choice = Depth(
                bores.field(key, ft, dim["name"], label, value * 1000), places, value, j, matching, num
            )
            if not end.cut:
                choice.midpoint = midpoint.references(nodes, history, source, choice)
            result[key] = choice
        except (KeyError, ValueError, IndexError, struct.error, StopIteration):
            continue
    check(result, "没有可单独修改的直壁端面。")
    return result


def move(x, op, delta):
    out = bytearray(x)
    lookup = {q.index: q for q in geom.parse(x)}
    seen = set()
    for end in op.ends:
        for ident in end.entities:
            check(ident not in seen)
            seen.add(ident)
            q = lookup[ident]
            offset = {"POINT": 24, "CIRCLE": 80, "LINE": 48, "PLANE": 72}[q.name]
            pt = q.values["centre" if q.name == "CIRCLE" else "pvec"]
            v = list(pt)
            v[op.axis] += end.direction * delta
            prism.write_node(out, q, offset, pt, v)
    if op.midpoint:
        midpoint.relocate(out, lookup, op, delta)
    return out


def translate_field(data, op, delta):
    out = bytearray(data)
    for pos, sign in op.at:
        check(near(doubles(data, pos, 1)[0], sign * op.value))
        put(out, pos, sign * (op.value + delta))
    return out


def extent(lookup, neighbor, j, coord):
    """Which end of the neighbouring wall is shared with this loop?"""
    sides = set()
    for lp in walk(lookup, neighbor.values["loop"], "next"):
        for h in walk(lookup, lp["halfedge"], "forward"):
            if h["vertex"]:
                q = lookup[lookup[h["vertex"]].values["point"]].values["pvec"][j]
            else:
                edge = lookup[h["edge"]]
                curve = lookup[edge.values["curve"]]
                check(curve.name == "CIRCLE")
                q = curve.values["centre"][j]
            if not near(q, coord):
                sides.add(1 if q < coord else -1)
    check(len(sides) == 1)
    return next(iter(sides))


def measures(lookup, end, j):
    """Area by the boundary integral; signed length of the changing walls."""
    area = perimeter = 0.0
    uv = [(j + 1) % 3, (j + 2) % 3]

    def project(pt):
        return pt[uv[0]], pt[uv[1]]

    def point(he):
        return project(lookup[lookup[he["vertex"]].values["point"]].values["pvec"])

    for loop in walk(lookup, lookup[end.face].values["loop"], "next"):
        steps = list(walk(lookup, loop["halfedge"], "forward"))
        for k, h in enumerate(steps):
            neighbour = lookup[lookup[lookup[h["other"]].values["loop"]].values["face"]]
            sign = extent(lookup, neighbour, j, end.coord)
            curve = lookup[lookup[h["edge"]].values["curve"]]
            if h["vertex"]:
                a, b = point(steps[k - 1]), point(h)
                area += (a[0] * b[1] - a[1] * b[0]) / 2
                if curve.name == "LINE":
                    perimeter += sign * math.dist(a, b)
                    continue
            d = curve.values
            r = d["radius"]
            pos = round(d["normal"][j]) * (1 if h["sense"] == d["sense"] else -1)
            if h["vertex"]:
                c = project(d["centre"])
                check(near(math.dist(c, a), r) and near(math.dist(c, b), r))
                start = math.atan2(a[1] - c[1], a[0] - c[0])
                finish = math.atan2(b[1] - c[1], b[0] - c[0])
                arc = ((finish - start) * pos) % math.tau
            else:
                arc = math.tau
            area += pos * r * r * (arc - math.sin(arc)) / 2
            perimeter += sign * r * arc
    check(abs(area) > 1e-12)
    return abs(area) * end.outward * end.direction, perimeter * end.direction


def redraw(data, op, delta):
    from NativeParameters import no_inversions

    result = bytearray(data)
    j = op.axis
    boxes = prism.table_boxes(data)
    limits = {}
    if op.midpoint:
        h = midpoint.cached_height(boxes, op)
        delta = op.value + delta - h
        op = replace(op, value=h, ends=(replace(op.ends[0], coord=h),))
    for end in op.ends:
        caps = [(t, b) for t, b in boxes if near(b[j + 3], end.coord) and near(b[j + 6], end.coord)]
        check(len(caps) == 1, "端面不能唯一匹配装配显示。")
        t, b = caps[0]
        first, n = t.descriptors[1]
        vertices = {struct.unpack_from("<3f", data, i) for i in range(first, first + 12 * n, 12)}
        check(vertices)
        limits[end.coord] = (end, vertices)

    def shift(pt):
        for coord, (end, vertices) in limits.items():
            if abs(pt[j] - coord) > 1e-7:
                continue
            if op.midpoint or pt in vertices or any(abs(math.dist(pt, c) - r) < 1e-7 for c, r in end.rims):
                return end.direction * delta
        if op.midpoint and 1e-7 < pt[j] < op.value - 1e-7:
            return delta / 2
        return 0

    for t, b in boxes:
        first, n = t.descriptors[1]
        diffs = []
        for i in range(first, first + 12 * n, 12):
            pt = struct.unpack_from("<3f", data, i)
            v = shift(pt)
            if v:
                struct.pack_into("<f", result, i + j * 4, pt[j] + v)
            diffs.append((pt[j], pt[j] + v))
        if not diffs:
            continue
        lo, hi = list(b[6:9]), list(b[3:6])
        lo[j] += min(q for p, q in diffs) - min(p for p, q in diffs)
        hi[j] += max(q for p, q in diffs) - max(p for p, q in diffs)
        if not (near(lo[j], b[j + 6]) and near(hi[j], b[j + 3])):
            put(result, t.end + 12, *nd.bounds(lo, hi))
    check(result != data)
    no_inversions(data, bytes(result))
    return bytes(result)


def placements(f, history, op, delta):
    """Move downstream sketches supported by the translated plane."""
    from SWProfile import walk_numbers

    out = bytearray(f)
    for i, q in enumerate(history[:-1]):
        if not q.get("plane") or q["number"] == op.support:
            continue
        origin, u, v = q["plane"]
        for end in op.ends:
            j = op.axis
            if not near(origin[j], end.coord) or not near(u[j], 0) or not near(v[j], 0):
                continue
            check(j == 2 and similar(u, (1.0, 0.0, 0.0)) and similar(v, (0.0, 1.0, 0.0)))
            a = bores.feature_start(f, q)
            b = bores.feature_start(f, history[i + 1])
            diff = end.direction * delta
            src = [
                k
                for k in walk_numbers(f, -end.coord)
                if a < k < b
                and similar(doubles(f, k - 16, 4), (0.0, 0.0, -end.coord, 1.0))
                and f[k - 17] == 0
            ]
            check(1 <= len(src) <= 2 and any(f[k + 16 : k + 18] == b"\x00\x01" for k in src))
            for k in src:
                put(out, k, -end.coord - diff)
                for d in (49, 89, 129):
                    if near(doubles(f, k - d, 1)[0], end.coord):
                        put(out, k - d, end.coord + diff)
            orig = list(origin)
            orig[j] += diff
            q["plane"][0] = tuple(orig)
    return out


def alter(raw, s, operations, fields, history):
    x = geom.transmit(s[nd.BODY], 0)
    lookup = {q.index: q for q in geom.parse(x)}
    f = s[nd.FEATURES]
    volume = area = 0.0
    before = Part(
        [],
        doubles(s[nd.LW], 4, 10),
        bores.signature([b for t, b in prism.table_boxes(s[nd.DISPLAY])]),
        operations=operations,
    )
    lo = list(before.envelope[6:9])
    hi = list(before.envelope[3:6])
    applied = []
    for op in operations:
        val = fields[op.param["key"]] / 1000
        check(
            math.isfinite(val) and 0.15 * op.value < val < op.value * 5 and not near(val, op.value),
            "深度超出可验证范围。",
        )
        delta = val - op.value
        for end in op.ends:
            v, a = measures(lookup, end, op.axis)
            area += a * delta
            volume += v * delta
            if near(lo[op.axis], end.coord):
                lo[op.axis] += delta * end.direction
            if near(hi[op.axis], end.coord):
                hi[op.axis] += delta * end.direction
        x = move(x, op, delta)
        f = translate_field(f, op, delta)
        if op.midpoint:
            f = midpoint.sketches(f, history, op, delta)
        f = placements(f, history, op, delta)
        item = next(q for q in history if q["number"] == op.param["feature"])
        dim = next(d for d in item["dimensions"] if d["name"] == op.param["name"])
        dim["value"] = val
        applied.append(replace(op, value=val))
    env = (
        before.envelope
        if similar(lo, before.envelope[6:9]) and similar(hi, before.envelope[3:6])
        else nd.bounds(lo, hi)
    )
    after = replace(before, envelope=env, operations=tuple(applied))
    block = body.encode(s[nd.BODY], x)
    props = body.compare(s[nd.BODY], block, volume, area, precise=True)
    display = before.reshape(s[nd.DISPLAY], after)
    if any(op.midpoint for op in operations):
        cached = doubles(s[nd.DISPLAY], 8, 10)
        check(similar(cached[3:9], prism.range_box([b for _, b in prism.table_boxes(s[nd.DISPLAY])])[3:9]))
        display = display.replace(struct.pack("<10d", *cached), struct.pack("<10d", *after.envelope))
    patch = {
        nd.BODY: block,
        nd.FEATURES: f,
        nd.CONFIG: body.mass_delta(s[nd.CONFIG], [props]),
        nd.DISPLAY: display,
    }
    prism.header_edits(raw, before.envelope, after.envelope, patch)
    result = nd.rewrite(raw, patch)
    return before, after, result, history


def linked_block(data, old, new, reflect):
    """Resolve the same station from the mirror's own loops and edge IDs."""
    x = geom.transmit(data, 0)
    lookup = {q.index: q for q in geom.parse(x)}
    ops = []
    shifted = []
    volume = area = 0.0
    for src, dst in zip(old.operations, new.operations, strict=True):
        check(not src.midpoint and all(e.cut for e in src.ends))
        sign = -1 if reflect == src.axis else 1
        mapped = []
        for e in src.ends:
            faces = []
            for q in lookup.values():
                if q.name != "FACE":
                    continue
                surf = lookup[q.values["surface"]]
                if surf.name != "PLANE" or not near(surf.values["pvec"][src.axis], sign * e.coord):
                    continue
                try:
                    parsed = cap(lookup, q, e.creator, src.axis, sign * e.support)
                    if parsed.outward == e.outward * sign and parsed.direction == e.direction * sign:
                        faces.append(parsed)
                except (ValueError, KeyError, IndexError):
                    continue
            check(len(faces) == 1)
            found = faces[0]
            v, a = measures(lookup, found, src.axis)
            delta = dst.value - src.value
            volume += v * delta
            area += a * delta
            mapped.append(found)
        op = replace(src, ends=tuple(mapped))
        x = move(x, op, dst.value - src.value)
        ops.append(op)
        shifted.append(replace(op, value=dst.value))
    edited = body.encode(data, x)
    masses = body.compare(data, edited, volume, area, precise=True)
    return edited, masses, tuple(ops), tuple(shifted)


def linked(raw, old, new, result, axis, streams, stock):
    from NativeLinks import STOCK

    output, props, ops, shifted = linked_block(streams[nd.BODY], old, new, axis)
    base, mass, _, _ = linked_block(stock, old, new, None)
    current, _ = body.solid(
        nd.unpack(nd.find_block(nd.read_blocks(result), nd.BODY), 32 * 1024**2), precise=True
    )
    for q in (props[2], mass[2]):
        for key in ("edges", "faces", "volume_mm3", "area_mm2"):
            check(math.isclose(q[key], current[key], rel_tol=1e-9, abs_tol=1.0e-5), "镜像切除与源件不一致。")
    box = doubles(streams[nd.LW], 4, 10)
    mesh = streams[nd.DISPLAY]
    before = Part([], box, bores.signature([b for t, b in prism.table_boxes(mesh)]), operations=ops)
    after = replace(before, operations=shifted)
    patch = {
        nd.BODY: output,
        STOCK: base,
        nd.CONFIG: body.mass_delta(streams[nd.CONFIG], [props]),
        nd.DISPLAY: before.reshape(mesh, after),
    }
    return before, after, nd.rewrite(raw, patch)


def cross_edit(raw, s, available, fields, history, source):
    from NativeOriginal import payload

    check(len(available) == 1)
    op = next(iter(available.values()))
    key = op.param["key"]
    diameter = midpoint.control(op, history)
    dia = diameter["key"]
    check(set(fields) <= {key, dia})
    if key in fields and abs(fields[key] - op.param["mm"]) > 1.0e-8:
        before, after, raw, history = alter(raw, s, (op,), fields, history)
        s = payload(raw)
        op = options(s, history, source)[key]
        if dia not in fields or abs(fields[dia] - diameter["mm"]) < 1e-8:
            return before, after, raw, history
    else:
        before = Part(
            [],
            doubles(s[nd.LW], 4, 10),
            bores.signature([b for t, b in prism.table_boxes(s[nd.DISPLAY])]),
            operations=(op,),
        )
        after = replace(before)
    check(dia in fields, "未修改尺寸。")
    r = fields[dia] / 2000
    new = midpoint.edit(raw, s, op, r, history)
    before.cross = (op.midpoint[0].radius, r)
    return before, after, new, history


def corrected_view(source, raw, history):
    """Repair stale cross-hole displays in memory; opening never edits the file."""
    from NativeOriginal import payload, provenance

    s = payload(raw)
    mesh = s[nd.DISPLAY]
    if similar(doubles(s[nd.LW], 4, 10)[3:9], doubles(mesh, 8, 10)[3:9]):
        return None
    ops = options(s, history, provenance(source)[0])
    op = next((entry for entry in ops.values() if entry.midpoint), None)
    if not op:
        return None
    old = midpoint.cached_height(prism.table_boxes(mesh), op)
    if near(old, op.value):
        return None
    display = redraw(mesh, op, 0.0)
    check(
        similar(
            prism.range_box([b for t, b in prism.table_boxes(display)])[3:9], doubles(s[nd.LW], 4, 10)[3:9]
        )
    )
    return display
