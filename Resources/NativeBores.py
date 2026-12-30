"""Find independent sketch-driven circular cuts through a saved native body."""

import math
import re
import struct
from dataclasses import dataclass, replace

import NativeDepth as nd
from NativeDepth import (
    BODY,
    CONFIG,
    DISPLAY,
    FEATURES,
    LW,
    check,
    doubles,
    near,
    put,
    similar,
)
from NativeDimensions import circle_point, expect, field, geometry, solid
from SWProfile import analytic


@dataclass
class Hole:
    axis: int
    start: float
    end: float
    uv: tuple
    center: tuple
    offsets: tuple
    witness: int | tuple | None
    blind: bool = False
    outer: bool = False
    cap_change: int | None = None
    surface: str | None = None

    def fits(self, box, radius):
        return (
            near(box[6 + self.axis], self.start)
            and near(box[3 + self.axis], self.end)
            and all(
                near(box[j], self.center[j])
                and near(box[3 + j], self.center[j] + radius)
                and near(box[6 + j], self.center[j] - radius)
                for j in range(3)
                if j != self.axis
            )
        )


@dataclass
class Cut:
    param: dict
    holes: list
    driving: int
    dimension: int
    radius: float
    diameter: float


@dataclass
class Perforated:
    cuts: list
    envelope: tuple
    face_boxes: tuple
    height: float = 0.0

    def box(self, _):
        return self.envelope


def feature_start(data, item):
    name = item["name"].encode("utf-16le")
    check(0 < len(name) < 510)
    token = b"\xff\xfe\xff" + bytes([len(name) // 2]) + name
    matches = []
    for hit in re.finditer(re.escape(token), data):
        if hit.end() + 12 < len(data) and struct.unpack_from("<I", data, hit.end() + 8)[0] == int(
            item["number"]
        ):
            matches.append(hit.end())
    check(len(matches) == 1)
    return matches[0]


def wall_records(nodes, xt, axis, center, radius):
    ends = []
    offsets = []
    for node in nodes:
        if node.name not in ("CYLINDER", "CIRCLE"):
            continue
        circle = node.name == "CIRCLE"
        vals = node.values
        point = vals["centre" if circle else "pvec"]
        direction = vals["normal" if circle else "axis"]
        if not (
            near(abs(direction[axis]), 1)
            and near(vals["radius"], radius)
            and all(near(center[j], point[j]) for j in range(3) if j != axis)
        ):
            continue
        if circle:
            ends.append(point[axis])
        else:
            owner = next(
                (face for face in nodes if face.index == vals["owner"] and face.name == "FACE"), None
            )
            check(owner is not None and owner.values["sense"] != vals["sense"], "轮廓不是内孔。")
        at = xt.find(struct.pack(">3d", *point), node.start, node.end)
        check(at >= 0)
        pos = at + (72 if circle else 48)
        check(pos + 8 <= node.end and near(doubles(xt, pos, 1, ">")[0], radius))
        offsets.append(pos)
    check(len(offsets) == 3 and len(ends) == 2 and not near(*ends))
    check(any(near(z, center[axis]) for z in ends))
    return tuple(offsets), sorted(ends)


def hole_at(plane, xy, radius, nodes, xt, data, start, limit, boxes):
    origin, u, v = plane
    axis = next((j for j in range(3) if near(u[j], 0) and near(v[j], 0)), None)
    check(axis is not None)
    center = tuple(a + b * xy[0] + c * xy[1] for a, b, c in zip(origin, u, v))
    offsets, ends = wall_records(nodes, xt, axis, center, radius)
    # The circle handle is stored on the rim, distinct from its centre.
    rim = []
    for i in range(start, limit - 16):
        x, y = doubles(data, i, 2)
        if abs(x - xy[0]) > 1e-7 and abs(y - xy[1]) > 1e-7 and near(math.hypot(x - xy[0], y - xy[1]), radius):
            rim.append(i)
    check(len(rim) == 1)
    hole = Hole(axis, min(ends), max(ends), xy, center, tuple(offsets), rim[0])
    check(sum(hole.fits(b, radius) for b in boxes) == 1, "缺少完整圆柱壁。")
    uv = [j for j in range(3) if j != axis]
    ends = []
    for z in (hole.start, hole.end):
        caps = [
            b
            for b in boxes
            if near(b[3 + axis], z)
            and near(b[6 + axis], z)
            and all(
                b[6 + j] <= center[j] - radius + 1e-8 and b[3 + j] >= center[j] + radius - 1e-8 for j in uv
            )
        ]
        check(len(caps) == 1)
        ends.append(all(near((caps[0][3 + j] - caps[0][6 + j]) / 2, radius) for j in uv))
    check(sum(ends) <= 1)
    hole.blind = any(ends)
    return hole


def driver(data, start, end, d):
    name = d["name"].encode("utf-16le")
    tag = b"\xff\xfe\xff" + bytes([len(name) // 2]) + name
    params = []
    for m in re.finditer(re.escape(tag), data[start:end]):
        i = start + m.end()
        if (
            data[i + 8 : i + 12] == b"\xff" * 4
            and data[i + 16 : i + 20] == b"\xff\xfe\xff\0"
            and near(doubles(data, i + 22, 1)[0], d["value"])
        ):
            params.append(i + 22)
    check(len(params) == 1)
    dims = [
        i
        for i in range(params[0] + 8, end - 272)
        if near(doubles(data, i, 1)[0], d["value"]) and near(doubles(data, i + 258, 1)[0], d["value"])
    ]
    check(len(dims) == 1)
    return params[0], dims[0]


def find(raw, history):
    from NativeRadial import radial

    try:
        shape = find_cuts(raw, history)
    except (ValueError, struct.error):
        return radial(raw, history)
    if any(row["type"] == "moRevolution_c" and row["state"] == "active" for row in history):
        # Recovering a later planar sketch must not displace editable
        # shoulders that belong to an earlier revolution.
        try:
            other = radial(raw, history)
        except (ValueError, struct.error):
            return shape
        used = {pos for cut in shape.cuts for h in cut.holes for pos in h.offsets}
        turns = [
            c
            for c in other.cuts
            if isinstance(c.holes[0].witness, tuple)
            and not any(used.intersection(h.offsets) for h in c.holes)
        ]
        shape.cuts[:0] = turns
    return shape


def find_cuts(raw, history):
    check(len(raw) <= 2 * 1024**2 and len({q["config"] for q in history}) == 1)
    candidates = []
    for i, sk in enumerate(history[:-1]):
        if (
            not sk.get("circles")
            or not sk.get("plane")
            or sk["state"] != "active"
            or history[i + 1]["type"] not in ("moICE_c", "moCut_c", "moExtrusion_c")
            or history[i + 1]["state"] != "active"
        ):
            continue
        for dim in sk["dimensions"]:
            if dim.get("kind") == "diameter" and dim["role"] == "driving" and dim.get("reference"):
                candidates.append((sk, history[i + 1], dim))
    check(candidates)
    s = geometry(raw)
    f = s[FEATURES]
    xt, nodes, _, _ = analytic(s[BODY], multiple=True)
    boxes = [doubles(s[DISPLAY], t.end + 12, 10) for t in nd.iter_tables(s[DISPLAY])]
    check(len(boxes) == sum(n.name == "FACE" for n in nodes))
    cuts = []
    for sk, feature, dim in candidates:
        try:
            indexes = {int(dim["reference"].split()[1])}
            for _ in range(len(sk.get("equal", []))):
                for match in sk.get("equal", []):
                    if indexes.intersection(match):
                        indexes.update(match)
            group = [(x, y) for j, x, y, r in sk["circles"] if j in indexes and near(2 * r, dim["value"])]
            check(len(group) == len(indexes) and 0 < len(group) <= 32)
            # A circle centred on the end of a profile line is not an
            # isolated hole. Its section area depends on both contours.
            check(not any(similar(pt, corner) for pt in group for corner in sk.get("corners", [])))
            start, end = feature_start(f, sk), feature_start(f, feature)
            check(start < end and end - start < 200000)
            at, record = driver(f, start, end, dim)
            r = dim["value"] / 2
            holes = [hole_at(sk["plane"], xy, r, nodes, xt, f, start, at, boxes) for xy in group]
            label = "孔径" if len(holes) == 1 else f"孔径 × {len(holes)}"
            param = field("C" + sk["number"] + dim["name"], sk, dim["name"], label, dim["value"] * 1000)
            cuts.append(Cut(param, holes, at, record, r, dim["value"]))
        except (ValueError, IndexError, struct.error, OverflowError):
            continue
    check(cuts)
    if sum(n.name == "BODY" for n in nodes) > 1:
        # A through circle on a shell or a surface body must never be
        # offered as an editable solid. Check all bodies together.
        solid(s[BODY], multiple=True)
    return Perforated(cuts, doubles(s[LW], 4, 10), signature(boxes))


def signature(boxes):
    # Keep every local face, including duplicate extents. Only round away
    # noise from serializing a transform (coordinates are in metres).
    return tuple(sorted(tuple(round(x, 10) for x in face) for face in boxes))


def verify_cached_faces(data, shape):
    boxes = [doubles(data, t.end + 12, 10) for t in nd.iter_tables(data)]
    check(boxes and signature(boxes) == shape.face_boxes, "装配缓存与原零件的面边界不匹配。")
    extents = tuple(min(b[j + 6] for b in boxes) for j in range(3)) + tuple(
        max(b[j + 3] for b in boxes) for j in range(3)
    )
    check(similar(extents, shape.envelope[6:9] + shape.envelope[3:6]), "装配外形与原零件不一致。")


def surface_id(data, table):
    """The sketch-entity surface reference in the wall's display record."""
    from SWAppearance import strings

    start = table.end + 336
    for at, _, value in strings(data, start, min(len(data), start + 512)):
        if at != start:
            break
        if re.match(r"^moFromSktEnt(?:3Int)?SurfIdRep_c,\d+,\d+,", value):
            return value
    return None


def saved_wall(data, boxes, hole, r):
    exact = [(t, hole) for t, b in boxes if hole.fits(b, r)]
    if exact or not hole.surface:
        return exact
    # A previous revision of the subassembly can have the same through
    # feature trimmed to a different free end. Its axis, diameter, fixed
    # end, side of that end, and full sketch-entity ID must still agree.
    matches = []
    k = hole.axis
    for t, b in boxes:
        lo, hi = b[k + 6], b[k + 3]
        if not (hi > lo and (near(lo, hole.start) or near(hi, hole.end))):
            continue
        cached = replace(hole, start=lo, end=hi)
        if cached.fits(b, r) and surface_id(data, t) == hole.surface:
            matches.append((t, cached))
    return matches


def reshape(data, old, new):
    from NativeParameters import no_inversions

    out = bytearray(data)
    changes = [
        (h, c.radius, d.radius)
        for c, d in zip(old.cuts, new.cuts)
        if not near(c.radius, d.radius)
        for h in c.holes
    ]
    tables = list(nd.iter_tables(data))
    # The facet strips may have additional samples interpolated on chords.
    # Match their exact coordinates on adjacent caps as well as the wall.
    rims = []
    boxes = [(t, doubles(data, t.end + 12, 10)) for t in tables]
    touched = set()
    for index, (hole, r, nr) in enumerate(changes):
        matches = saved_wall(data, boxes, hole, r)
        check(len(matches) == 1 and matches[0][0].start not in touched, "装配孔壁不唯一。")
        wall, hole = matches[0]
        changes[index] = (hole, r, nr)
        touched.add(wall.start)
        start, count = wall.descriptors[1]
        normals, n = wall.descriptors[2]
        check(n == count)
        samples = set()
        for i in range(count):
            pt = struct.unpack_from("<3f", data, start + 12 * i)
            normal = struct.unpack_from("<3f", data, normals + 12 * i)
            projection = sum(normal[j] * (pt[j] - hole.center[j]) for j in range(3) if j != hole.axis)
            if hole.outer:
                projection = -projection
            check(-1.001 * r < projection < -0.94 * r, "孔壁法向与实体不一致。")
            samples.add(pt)
        rims.append(samples)
    for t, face in boxes:
        i = t.end
        start, count = t.descriptors[1]
        for k, (hole, r, nr) in enumerate(changes):
            axis = hole.axis
            uv = [a for a in range(3) if a != axis]
            center = hole.center
            if (
                face[axis + 3] < hole.start - 2e-7
                or face[axis + 6] > hole.end + 2e-7
                or any(face[j + 3] < center[j] - r - 2e-7 or face[j + 6] > center[j] + r + 2e-7 for j in uv)
            ):
                continue
            cylinder = hole.fits(face, r)
            bottom = (
                hole.blind
                and near(face[3 + axis], face[6 + axis])
                and any(near(face[3 + axis], z) for z in (hole.start, hole.end))
                and all(near(face[j], center[j]) and near(face[j + 3], center[j] + r) for j in uv)
            )
            if cylinder or bottom:
                lo, hi = list(face[6:9]), list(face[3:6])
                for j in uv:
                    lo[j], hi[j] = center[j] - nr, center[j] + nr
                put(out, i + 12, *nd.bounds(lo, hi))
                if i + 288 <= len(data) and near(doubles(data, i + 280, 1)[0], r):
                    put(out, i + 280, nr)
            for pos in range(start, start + 12 * count, 12):
                pt = list(struct.unpack_from("<3f", data, pos))
                dist = math.hypot(*(pt[j] - center[j] for j in uv))
                if tuple(pt) not in rims[k] and (
                    min(abs(pt[axis] - hole.start), abs(pt[axis] - hole.end)) > 1e-7 or abs(dist - r) > 1e-7
                ):
                    continue
                for j in uv:
                    pt[j] = center[j] + (pt[j] - center[j]) * nr / r
                struct.pack_into("<3f", out, pos, *pt)
    no_inversions(data, bytes(out))
    return bytes(out)


def revise(s, xt, old, new):
    """Update the selected dimensions, sketch handles and the linked analytic circles."""
    f = bytearray(s[FEATURES])
    changed = set()
    delta = 0.0
    for src, dst in zip(old.cuts, new.cuts):
        r, nr = src.radius, dst.radius
        if near(r, nr):
            continue
        expect(f, (src.driving, src.dimension, src.dimension + 258), 2 * r, 2 * nr)
        for rel in (234, 300, 316, 322, 338):
            if near(doubles(s[FEATURES], src.dimension + rel, 1)[0], 2 * r):
                put(f, src.dimension + rel, 2 * nr)
        for hole in src.holes:
            if isinstance(hole.witness, tuple):
                expect(f, hole.witness, -r, -nr)
            elif hole.witness is not None:
                circle_point(f, hole.witness, *hole.uv, r, *hole.uv, nr)
            for pos in hole.offsets:
                check(pos not in changed and near(doubles(xt, pos, 1, ">")[0], r))
                changed.add(pos)
                put(xt, pos, nr, endian=">")
            delta += (-1 if hole.outer else 1) * math.pi * (r * r - nr * nr) * (hole.end - hole.start)
        # Diameter witness pairs associated with the selected sketch circle.
        for at in range(src.dimension + 16, src.dimension + 112, 8):
            x = doubles(s[FEATURES], at, 1)[0]
            for center in src.holes[0].uv:
                if near(abs(x - center), r):
                    put(f, at, center + math.copysign(nr, x - center))
                    break
    check(changed)
    expected_area = sum(
        2
        * math.pi
        * (d.radius - c.radius)
        * (
            (h.end - h.start)
            + (h.cap_change if h.cap_change is not None else (0 if h.blind else -1)) * (c.radius + d.radius)
        )
        * 1e6
        for c, d in zip(old.cuts, new.cuts)
        for h in c.holes
    )
    return f, delta, expected_area


def edit(raw, old, new):
    s = geometry(raw)
    xt, tag, rest = nd.read_partition(s[BODY])
    f, delta, expected_area = revise(s, xt, old, new)
    updated = nd.partition(xt, tag, rest)
    b0, _ = solid(s[BODY], multiple=True)
    b1, props = solid(updated, multiple=True)
    check(
        b0.get("topology") == b1.get("topology")
        and b0["edges"] == b1["edges"]
        and b0["faces"] == b1["faces"]
        and abs(b1["volume_mm3"] - b0["volume_mm3"] - delta * 1e9) < 1e-4,
        "孔径改变会影响相邻面，未能保持原始拓扑。",
    )
    check(abs(b1["area_mm2"] - b0["area_mm2"] - expected_area) < 1e-4, "通孔表面积与预期不一致。")
    cfg = mass_cache(s[CONFIG], b0, b1, props)
    return nd.rewrite(raw, {BODY: updated, FEATURES: f, DISPLAY: reshape(s[DISPLAY], old, new), CONFIG: cfg})


def mass_cache(data, b0, b1, props):
    cfg = bytearray(data)
    for i in (-743, -473, -469):
        at = len(cfg) + i
        vol = doubles(cfg, at, 1)[0]
        if not near(vol, b0["volume_mm3"] * 1e-9):
            continue
        density = doubles(cfg, at + 16, 1)[0] / vol
        check(0 < density < 1e7)
        m = props.MatrixOfInertia()
        inertia = [
            m.Value(j, k) * density * 1e-15 for j, k in ((1, 1), (2, 2), (3, 3), (1, 2), (1, 3), (2, 3))
        ]
        put(
            cfg,
            at - 24,
            *[x * 0.001 for x in props.CentreOfMass().Coord()],
            props.Mass() * 1e-9,
            b1["area_mm2"] * 1e-6,
            props.Mass() * density * 1e-9,
            *inertia,
        )
    return cfg
