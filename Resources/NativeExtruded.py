"""Recover extrusion dimensions from analytic faces and rational spline walls.

A selected body must have a unique pair of end planes. Each modified field is
located in a typed Parasolid record and checked against the decoded value. No
vertices are inferred by fitting the rendering mesh.
"""

import math
import struct
from dataclasses import dataclass, replace

import NativeBodyEdit as edit
import NativeBores as bores
import NativeDepth as nd
import NativeGeometry as ng
from NativeDepth import check, doubles, near, put, similar
from NativeRecognition import LOCAL, unit
from SWMotion import dot, scale
from NativeSolve import add
from sldprt.blocks import find_block, read_blocks


def write_node(buffer, node, end_offset, old, new):
    pos = node.end - end_offset
    check(pos >= node.start and pos + 8 * len(old) <= node.end)
    check(
        struct.pack(">" + str(len(old)) + "d", *old) == buffer[pos : pos + len(old) * 8],
        "实体坐标记录不能唯一匹配。",
    )
    check(len(old) == len(new) and all(math.isfinite(x) and abs(x) < 1.0e8 for x in new))
    put(buffer, pos, *new, endian=">")


def point_bounds(points):
    cols = list(zip(*points))
    check(len(cols) == 3)
    return nd.bounds([min(c) for c in cols], [max(c) for c in cols])


def range_box(boxes):
    return nd.bounds(
        [min(b[j + 6] for b in boxes) for j in range(3)], [max(b[j + 3] for b in boxes) for j in range(3)]
    )


def table_boxes(mesh):
    return [(t, doubles(mesh, t.end + 12, 10)) for t in nd.iter_tables(mesh)]


def within(box, envelope, tol=1e-7):
    return all(envelope[j + 6] - tol <= box[j + 6] <= box[j + 3] <= envelope[j + 3] + tol for j in range(3))


def header_edits(raw, old, new, edits):
    if similar(old, new):
        return
    blocks = read_blocks(raw)
    for key in (nd.CONFIG, nd.LW, "Header2", nd.CONFIG + "-ModelHeader", nd.DISPLAY):
        if key in edits:
            data = edits[key]
        else:
            block = find_block(blocks, key)
            if not block:
                continue
            data = nd.unpack(block, 128 * 1024**2)
        oldbox = struct.pack("<10d", *old)
        if key == nd.LW:
            check(data[4:84] == oldbox)
        if oldbox in data:
            edits[key] = data.replace(oldbox, struct.pack("<10d", *new))


@dataclass
class Prism:
    body: int
    kind: str
    axis: tuple
    base: float
    length: float
    vbox: tuple
    count: int
    whole: bool = True

    @property
    def key(self):
        return "IP" + str(self.body + 1)

    def tables(self, data):
        tables = table_boxes(data)
        if not self.whole:
            tables = [(t, b) for t, b in tables if within(b, self.vbox)]
        check(len(tables) == self.count, "选中实体的面数和显示缓存不一致。")
        return tables


@dataclass
class SolidFeature(bores.Perforated):
    profile: Prism = None


def profile(nodes, index, whole):
    lookup = {s.index: s for s in nodes}
    surfaces = [lookup[s.values["surface"]] for s in nodes if s.name == "FACE"]
    shapes = {p.name for p in surfaces}
    check(sum(q.name == "BODY" for q in nodes) == 1 and len(surfaces) >= 4)
    verts = [q.values["pvec"] for q in nodes if q.name == "POINT"]
    check(verts)
    if shapes == {"PLANE"}:
        check(all(q.name not in ("NURBS_SURF", "NURBS_CURVE", "TRIMMED_CURVE", "CIRCLE") for q in nodes))
        kind = "矩形拉伸" if len(surfaces) == 6 and len(verts) == 8 else "折面轮廓"
        check(whole or kind == "矩形拉伸")
        axis = (0.0, 0.0, 1.0)
    else:
        check(shapes <= {"PLANE", "CYLINDER", "B_SURFACE"} and "CYLINDER" in shapes)
        axis = tuple(unit(next(s.values["axis"] for s in surfaces if s.name == "CYLINDER")))
        if axis[max(range(3), key=lambda j: abs(axis[j]))] > 0:
            axis = scale(axis, -1)
        kind = "圆柱拉伸" if len(surfaces) == 4 else "等截面拉伸"
        check(
            whole and all(p.name != "CYLINDER" or near(abs(dot(axis, p.values["axis"])), 1) for p in surfaces)
        )
        for q in nodes:
            if q.name in ("NURBS_SURF", "NURBS_CURVE"):
                dims = q.values["vertex_dim"]
                check(dims == 3 + int(q.values["rational"]))
            check(q.name not in ("SP_CURVE", "TRIMMED_CURVE", "INTERSECTION", "ELLIPSE"))
    amounts = [dot(p, axis) for p in verts]
    low, high = min(amounts), max(amounts)
    check(1e-6 < high - low < 10)
    planes = [p.values for p in surfaces if p.name == "PLANE"]
    ends = [dot(p["pvec"], axis) for p in planes if near(abs(dot(p["normal"], axis)), 1.0)]
    check(any(near(low, x) for x in ends) and any(near(high, x) for x in ends))
    if kind != "折面轮廓":
        check(all(near(v, low) or near(v, high) for v in amounts))
        check(
            all(near(abs(dot(p["normal"], axis)), 1.0) or near(dot(p["normal"], axis), 0.0) for p in planes)
        )
        check(len(ends) == 2)
    return Prism(index, kind, axis, low, high - low, point_bounds(verts), len(surfaces), whole)


def recognize(raw, display=None):
    data = edit.payload(raw, display)
    records = edit.local_bodies(data[LOCAL])
    boxes = table_boxes(data[nd.DISPLAY])
    env = doubles(data[nd.LW], 4, 10)
    for i, (a, b, xt) in enumerate(records):
        if len(records) > 1 and len(xt) > 48 * 1024:
            continue
        try:
            candidate = profile(ng.parse(xt), i, len(records) == 1)
            if boxes:
                tables = candidate.tables(data[nd.DISPLAY])
                if not candidate.whole:
                    check(similar(range_box([bb for t, bb in tables])[3:9], candidate.vbox[3:9]))
                    # Pick an internal free end to keep the overall envelope unchanged.
                    check(candidate.vbox[5] < env[5] - 1e-6)
            return SolidFeature([], env, bores.signature([b for t, b in boxes]), profile=candidate)
        except (ValueError, IndexError, KeyError, OverflowError, struct.error):
            continue
    raise ValueError("未找到可验证的等截面拉伸或封闭折面。")


def label(shape, history, raw):
    q = shape.profile
    kind = q.kind
    title = "轮廓高度" if kind == "折面轮廓" else "拉伸厚度"
    entry = dict(
        number="recovered",
        name="识别特征 · " + kind,
        type="RecognizedExtrusion",
        config=history[0]["config"],
        state="active",
        dimensions=[dict(name="D1", unit="m", value=q.length)],
    )
    history.append(entry)
    field = dict(feature="recovered", name="D1", title=title, mm=round(q.length * 1000, 8), key=q.key)
    if not q.whole:
        field["coordinates"] = f"实体 {q.body + 1}"
    return dict(fields=[field], mm=0, sha=nd.digest(raw))


def mapper(shape, value):
    n = shape.axis
    factor = value / shape.length

    def along(point):
        return add(point, scale(n, (factor - 1) * (dot(point, n) - shape.base)))

    def direction(v, normal=False):
        multiplier = 1 / factor if normal else factor
        return unit(add(v, scale(n, (multiplier - 1) * dot(n, v))))

    return along, direction


def modify(xt, shape, value):
    along, direction = mapper(shape, value)
    out = bytearray(xt)
    nodes = ng.parse(xt)
    for q in nodes:
        d = q.values
        if q.name == "POINT":
            write_node(out, q, 24, d["pvec"], along(d["pvec"]))
        elif q.name == "LINE":
            write_node(
                out,
                q,
                48,
                d["pvec"] + d["direction"],
                list(along(d["pvec"])) + list(direction(d["direction"])),
            )
        elif q.name == "CIRCLE":
            check(near(abs(dot(d["normal"], shape.axis)), 1))
            write_node(out, q, 80, d["centre"], along(d["centre"]))
        elif q.name == "PLANE":
            n = direction(d["normal"], True)
            tangent = direction(d["x_axis"])
            check(abs(dot(n, tangent)) < 1e-8)
            write_node(out, q, 72, d["pvec"] + d["normal"] + d["x_axis"], [*along(d["pvec"]), *n, *tangent])
    lookup = {n.index: n for n in nodes}
    seen = set()
    for q in nodes:
        if q.name not in ("NURBS_CURVE", "NURBS_SURF"):
            continue
        d = q.values
        poles = lookup[d["bspline_vertices"]]
        if poles.index in seen:
            continue
        seen.add(poles.index)
        v = poles.values["vertices"]
        stride = d["vertex_dim"]
        check(len(v) % stride == 0 and len(v) < 100000)
        new = []
        for i in range(0, len(v), stride):
            weight = v[i + 3] if stride == 4 else 1.0
            check(1.0e-8 < weight < 1.0e6)
            p = scale(v[i : i + 3], 1 / weight)
            new.extend(scale(along(p), weight))
            if stride == 4:
                new.append(weight)
        write_node(out, poles, len(v) * 8, v, new)
    return out


def reshape(data, old, new):
    from NativeParameters import no_inversions

    a, b = old.profile, new.profile
    along, direction = mapper(a, b.length)
    out = bytearray(data)
    axis = a.axis
    axial = max(abs(v) for v in axis) > 1 - 1e-10
    for table, box in a.tables(data):
        first, count = table.descriptors[1]
        normals, n = table.descriptors[2]
        check(n == count and count > 0)
        heights = []
        for j in range(count):
            p = struct.unpack_from("<3f", data, first + j * 12)
            normal = struct.unpack_from("<3f", data, normals + j * 12)
            heights.append(dot(p, axis) - a.base)
            struct.pack_into("<3f", out, first + j * 12, *along(p))
            struct.pack_into("<3f", out, normals + j * 12, *direction(normal, True))
        if axial:
            lo = along(box[6:9])
            hi = along(box[3:6])
        elif max(heights) - min(heights) < 1e-7:
            shift = scale(
                axis,
                b.length - a.length
                if near(sum(heights) / count, a.length) or min(heights) > a.length / 2
                else 0.0,
            )
            lo = add(box[6:9], shift)
            hi = add(box[3:6], shift)
        else:
            shift = b.length - a.length
            lo = add(box[6:9], [min(x, 0) * shift for x in axis])
            hi = add(box[3:6], [max(x, 0) * shift for x in axis])
        put(out, table.end + 12, *nd.bounds(lo, hi))
    no_inversions(data, bytes(out))
    return bytes(out)


def change(raw, fields, display=None):
    old = recognize(raw, display)
    shape = old.profile
    check(set(fields) == {shape.key})
    value = fields[shape.key] / 1000
    check(
        0.1 * shape.length < value < 5 * shape.length and not near(value, shape.length),
        "请输入新的有效高度。",
    )
    data = edit.payload(raw, display)
    records = edit.local_bodies(data[LOCAL])
    a, b, xt = records[shape.body]
    source = data[LOCAL][a:b]
    result = edit.encode(source, modify(xt, shape, value))
    props = edit.compare(source, result)
    original, _, updated, _ = props
    check(
        abs(original["volume_mm3"] * value / shape.length - updated["volume_mm3"])
        < max(0.0001, updated["volume_mm3"] * 1e-6),
        "实体体积未按识别轮廓更新。",
    )
    along, _ = mapper(shape, value)
    if shape.whole:
        amount = value - shape.length
        if max(abs(x) for x in shape.axis) > 1 - 1e-10:
            envelope = nd.bounds(along(old.envelope[6:9]), along(old.envelope[3:6]))
        else:
            envelope = nd.bounds(
                add(old.envelope[6:9], [min(x, 0) * amount for x in shape.axis]),
                add(old.envelope[3:6], [max(x, 0) * amount for x in shape.axis]),
            )
    else:
        check(along(shape.vbox[3:6])[2] < old.envelope[5] - 1e-6)
        envelope = old.envelope
    new = replace(old, profile=replace(shape, length=value), envelope=envelope)
    patches = {
        LOCAL: edit.replace_local(data[LOCAL], records, {shape.body: result}),
        nd.CONFIG: edit.mass_delta(data[nd.CONFIG], [props]),
    }
    if old.face_boxes:
        mesh = reshape(data[nd.DISPLAY], old, new)
        if display is None:
            patches[nd.DISPLAY] = mesh
        if shape.whole:
            check(similar(range_box([b for t, b in table_boxes(mesh)])[3:9], new.envelope[3:9]))
    else:
        mesh = None
    header_edits(raw, old.envelope, new.envelope, patches)
    saved = nd.rewrite(raw, patches)
    check(near(profile(ng.parse(ng.transmit(result, 0)), shape.body, shape.whole).length, value))
    back = recognize(saved, mesh if display is not None else None)
    check(
        back.profile.key == shape.key and near(back.profile.length, value), "重开后的高度或驱动面发生变化。"
    )
    return old, new, saved
