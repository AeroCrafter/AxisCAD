"""History-preserving changes for recognized native sketches and edge fillets.

The existing feature, sketch, surface, edge and face IDs must survive every
transaction. All coordinates are in metres except fields passed to the UI.
"""

import math
import re
import struct
import sys
from dataclasses import dataclass, replace

import NativeDepth as nd
from NativeDepth import (
    BODY,
    CONFIG,
    DISPLAY,
    FEATURES,
    LW,
    bounds,
    check,
    doubles,
    iter_tables,
    near,
    put,
    similar,
)
from NativeFeatureReader import records
from sldprt.blocks import find_block, read_blocks
from SWProfile import analytic


def expect(buf, offsets, original, updated):
    for offset in offsets:
        check(near(doubles(buf, offset, 1)[0], original), "尺寸和几何记录不同步，已停止。")
        put(buf, offset, updated)


def geometry(raw):
    blocks = read_blocks(raw)
    return {k: nd.unpack(find_block(blocks, k), 2 * 1024**2) for k in (BODY, FEATURES, DISPLAY, CONFIG, LW)}


def circle_point(f, at, x, y, r, nx, ny, nr):
    u, v = doubles(f, at, 2)
    check(near(math.hypot(u - x, v - y), r))
    put(f, at, nx + (u - x) * nr / r, ny + (v - y) * nr / r)


@dataclass(frozen=True)
class Plate:
    # Single X-Y sketch, two equal through circles and one transverse fillet.
    top: float
    pitch: float
    radius: float
    fillet: float
    height: float = 0.022
    half: float = 0.0225
    width: float = 0.006

    @property
    def centers(self):
        return self.half - self.top, self.half - self.top - self.pitch

    @property
    def corner(self):
        return self.fillet - self.half, self.height - self.fillet

    def box(self, h):
        return bounds((-self.width, -self.half, 0), (self.width, self.half, h))

    def volume(self):
        area = 4 * self.width * self.half - 2 * math.pi * self.radius**2
        return area * self.height - 2 * self.width * (1 - math.pi / 4) * self.fillet**2

    def validate(self):
        check(
            self.radius > 0.00005
            and self.radius < self.width - 0.0001
            and self.pitch > 2 * self.radius + 0.0001
            and self.top > self.radius + 0.0001
            and self.centers[1] + self.half > self.radius + self.fillet + 0.0001
            and 0.00005 < self.fillet < self.height - 0.0001,
            "孔或圆角超出边界，或与相邻轮廓相交。",
        )


def plate(raw):
    s = geometry(raw)
    f = s[FEATURES]
    check(len(f) == 27090 and f.count(b"moExtrusion_c") == 1 and f.count(b"Fillet_c") == 1)
    check(struct.unpack_from("<I", s[BODY], 20)[0] == 8507)

    def val(pos):
        return doubles(f, pos, 1)[0]

    shape = Plate(val(10298), val(10580), val(9268) / 2, val(24882))
    shape.validate()
    check(similar(doubles(s[LW], 4, 10), shape.box(shape.height)))
    check(near(val(22235), shape.height) and near(val(9999), shape.width * 2))
    check(near(val(10862), shape.centers[1] + shape.half))
    for i, y in zip((7595, 7904), shape.centers):
        check(near(val(i), y) and near(math.hypot(val(i + 134), val(i + 142) - y), shape.radius))
    return shape


def plate_sketch(f, old, new):
    out = bytearray(f)
    a, b = old.centers
    u, v = new.centers
    # Current driving parameters and their dimension witnesses. Previous
    # values in the list of sketch states are not global replacements.
    expect(out, (9268, 12905, 13163, 13227, 13243), 2 * old.radius, 2 * new.radius)
    expect(out, (10298, 16155, 16179, 16221, 16237), old.top, new.top)
    expect(out, (10580, 17590, 17614, 17656, 17672), old.pitch, new.pitch)
    expect(out, (10862, 19025, 19049), b + old.half, v + new.half)
    expect(out, (7595, 13139, 15945, 15969, 17380, 17404), a, u)
    expect(out, (7904, 17428, 17452, 18815, 18839), b, v)
    for at, y, ny in ((7729, a, u), (8038, b, v)):
        circle_point(out, at, 0, y, old.radius, 0, ny, new.radius)
    for offsets, sign in [((12929, 12953), -1), ((12977, 13001), 1)]:
        expect(out, offsets, a + sign * old.radius, u + sign * new.radius)
    expect(out, (24882, 25161, 25395, 25419, 26750), old.fillet, new.fillet)
    expect(out, (25875, 25891), -old.fillet, -new.fillet)
    y, z = old.corner
    ny, nz = new.corner
    expect(out, (24921, 24945), y, ny)
    expect(out, (24929, 24953, 25062), z, nz)
    expect(out, (25070,), -y, -ny)
    return out


def plate_body(data, old, new):
    xt, nodes, tag, rest = analytic(data)
    counts = [0, 0, 0, 0]
    y0, z0 = old.corner
    y1, z1 = new.corner
    for node in nodes:
        kind = node.name
        if kind not in ("CIRCLE", "CYLINDER", "POINT", "LINE"):
            continue
        p = node.values
        x, y, z = p["centre" if kind == "CIRCLE" else "pvec"]
        ty, tz = y, z
        if kind in ("CIRCLE", "CYLINDER"):
            r = p["radius"]
            if near(y, y0) and near(z, z0) and near(r, old.fillet):
                ty, tz, nr = y1, z1, new.fillet
                counts[0] += 1
            else:
                check(near(x, 0) and near(r, old.radius) and (near(z, 0) or near(z, old.height)))
                index = next((i for i, v in enumerate(old.centers) if near(y, v)), None)
                check(index is not None)
                ty, nr = new.centers[index], new.radius
                counts[1] += 1
        elif near(abs(x), old.width) and near(y, -old.half) and near(z, z0):
            tz = z1
            counts[2] += 1
        elif near(abs(x), old.width) and near(y, y0) and near(z, old.height):
            ty = y1
            counts[3] += 1
        else:
            continue
        marker = struct.pack(">3d", x, y, z)
        at = xt.find(marker, node.start, node.end)
        check(at >= 0 and xt.find(marker, at + 1, node.end) == -1)
        put(xt, at, x, ty, tz, endian=">")
        if kind in ("CIRCLE", "CYLINDER"):
            offset = at + (72 if kind == "CIRCLE" else 48)
            check(near(doubles(xt, offset, 1, ">")[0], r))
            put(xt, offset, nr, endian=">")
    check(counts == [3, 6, 3, 3], "圆角和直孔的拓扑与草图不符。")
    return nd.partition(xt, tag, rest)


def plate_mesh(data, old, new):
    out = bytearray(data)
    tables = list(iter_tables(data))
    check(len(tables) == 9, "无法对应装配中的垫块面。")
    y0, z0 = old.corner
    y1, z1 = new.corner
    found = set()
    for table in tables:
        i = table.end
        face = doubles(data, i + 12, 10)
        lo, hi = list(face[6:9]), list(face[3:6])
        # Cap, flat end, cylindrical wall and the fillet itself.
        if near(lo[2], old.height):
            lo[1] = y1
        if near(hi[1], -old.half):
            hi[2] = z1
        if near(lo[2], z0) and near(hi[1], y0):
            lo[2], hi[1] = z1, y1
            found.add("fillet")
            expect(out, (i + 240,), y0, y1)
            expect(out, (i + 248,), z0, z1)
            expect(out, (i + 280,), old.fillet, new.fillet)
        for k, (center, dest) in enumerate(zip(old.centers, new.centers)):
            if near(face[1], center) and near(hi[0], old.radius):
                found.add(k)
                hi[:2] = [new.radius, dest + new.radius]
                lo[:2] = [-new.radius, dest - new.radius]
                expect(out, (i + 240,), center, dest)
                expect(out, (i + 280,), old.radius, new.radius)
        put(out, i + 12, *bounds(lo, hi))
        start, count = table.descriptors[1]
        for pos in range(start, start + 12 * count, 12):
            x, y, z = struct.unpack_from("<3f", data, pos)
            if abs(math.hypot(y - y0, z - z0) - old.fillet) < 1e-7 and y <= y0 + 1e-7 and z >= z0 - 1e-7:
                scale = new.fillet / old.fillet
                y, z = y1 + (y - y0) * scale, z1 + (z - z0) * scale
            else:
                for center, dest in zip(old.centers, new.centers):
                    if abs(math.hypot(x, y - center) - old.radius) < 1e-7:
                        scale = new.radius / old.radius
                        x, y = x * scale, dest + (y - center) * scale
                        break
            struct.pack_into("<3f", out, pos, x, y, z)
        # Line ends outside the face bounds and their separate stroke data.
        for offset in (336, 364, 392, 420, 448, 476, 504):
            if i + offset + 8 > len(out):
                break
            val = doubles(data, i + offset, 1)[0]
            if near(val, y0):
                put(out, i + offset, y1)
            if near(val, z0):
                put(out, i + offset, z1)
    check(found == {0, 1, "fillet"})
    return bytes(out)


def solid(data, *, multiple=False, precise=False, selected=None):
    # Native B-rep to Open CASCADE in memory. Never construct an exchange file.
    sys.path.insert(0, str(nd.TOOLS / "sld2step"))
    from OCP.BRepGProp import BRepGProp
    from OCP.GProp import GProp_GProps
    from sld2step import convert_bodies

    _, nodes, _, _ = analytic(data, multiple=multiple)
    if selected is not None:
        # Do not re-heal unrelated bodies in a multi-body partition. The edit
        # validator ties every changed edge and surface to a selected solid.
        check(selected and set(selected) <= {n.index for n in nodes if n.name == "BODY"})
        nodes = [n for n in nodes if n.name != "BODY" or n.index in selected]
    shapes, report = convert_bodies(nodes)
    count = sum(n.name == "BODY" for n in nodes)
    check(len(shapes) == len(report.bodies) == count and not report.errors)
    props = GProp_GProps()
    for shape, part in zip(shapes, report.bodies, strict=True):
        check(part["valid"] and part["solids"] == 1 and not part["face_errors"], "实体检查失败。")
        local = GProp_GProps()
        if precise:
            # Adaptive quadrature is needed to resolve a small cap displacement
            # against a very large tapered or spline-trimmed solid.
            error = BRepGProp.VolumeProperties_s(shape, local, 1.0e-11, True, False)
            check(0 <= error < 1.0e-8, "体积积分未收敛。")
            surface = GProp_GProps()
            error = BRepGProp.SurfaceProperties_s(shape, surface, 1.0e-11, False)
            check(0 <= error < 1.0e-8 and surface.Mass() > 0, "表面积积分未收敛。")
            part["volume_mm3"] = local.Mass()
            part["area_mm2"] = surface.Mass()
        else:
            BRepGProp.VolumeProperties_s(shape, local)
        check(local.Mass() > 0)
        props.Add(local)
    body = report.bodies[0]
    if count > 1:
        body = {
            key: sum(q[key] for q in report.bodies) for key in ("volume_mm3", "area_mm2", "faces", "edges")
        }
        body["topology"] = [(q["faces"], q["edges"]) for q in report.bodies]
    return body, props


def edit_plate(raw, old, new):
    from NativeParameters import no_inversions

    s = geometry(raw)
    new.validate()
    patch = {
        FEATURES: plate_sketch(s[FEATURES], old, new),
        BODY: plate_body(s[BODY], old, new),
        DISPLAY: plate_mesh(s[DISPLAY], old, new),
    }
    no_inversions(s[DISPLAY], patch[DISPLAY])
    cfg = bytearray(s[CONFIG])
    at = len(cfg) - 469
    volume = doubles(cfg, at, 1)[0]
    check(near(volume, old.volume()))
    density = doubles(cfg, at + 16, 1)[0] / volume
    body, props = solid(patch[BODY])
    check(body["faces"] == 9 and math.isclose(body["volume_mm3"], new.volume() * 1e9, abs_tol=1e-5))
    inertia = props.MatrixOfInertia()
    values = [
        inertia.Value(i, j) * density * 1e-15 for i, j in ((1, 1), (2, 2), (3, 3), (1, 2), (1, 3), (2, 3))
    ]
    put(
        cfg,
        at - 24,
        *[x * 0.001 for x in props.CentreOfMass().Coord()],
        new.volume(),
        body["area_mm2"] * 1e-6,
        new.volume() * density,
        *values,
    )
    patch[CONFIG] = cfg
    result = nd.rewrite(raw, patch)
    check(plate(result) == new)
    return result


def field(key, feature, name, title, mm):
    return {"key": key, "feature": feature["number"], "name": name, "title": title, "mm": round(mm, 8)}


def controls(shape, history):
    sketches = [i for i in history if i["type"] == "moProfileFeature_c" and i["state"] == "active"]
    bosses = [i for i in history if i["type"] == "moExtrusion_c" and i["state"] == "active"]
    if len(sketches) != 1 or len(bosses) != 1:
        return []
    sketch = sketches[0]
    dimensions = {
        q["name"]: q["value"] for q in sketch["dimensions"] if q.get("role") == "driving" and q["unit"] == "m"
    }
    result = []
    if isinstance(shape, Plate):
        fillets = [i for i in history if i["type"] == "Fillet_c" and i["state"] == "active"]
        if len(fillets) != 1 or sketch["number"] != "71" or fillets[0]["number"] != "92":
            return []
        for name, value in zip(
            ("D1", "D2", "D3", "D4", "D5"),
            (2 * shape.radius, 2 * shape.width, shape.top, shape.pitch, shape.centers[-1] + shape.half),
        ):
            check(near(dimensions.get(name, -1), value))
        return [
            field("hole", sketch, "D1", "通孔直径", 2000 * shape.radius),
            field("top", sketch, "D3", "上端至首孔", shape.top * 1000),
            field("pitch", sketch, "D4", "两孔中心距", shape.pitch * 1000),
            field("fillet", fillets[0], "D1", "圆角半径", shape.fillet * 1000),
        ]
    if not shape.holes:
        for key, radius, label in [("diameter", shape.radius, "外径"), ("bore", shape.inner, "内孔直径")]:
            if radius <= 0:
                continue
            names = [k for k, v in dimensions.items() if near(v, 2 * radius)]
            # Do not treat a wall offset as an independent diameter.
            if len(names) == 1 and (
                not shape.inner
                or all(any(near(v, 2 * r) for v in dimensions.values()) for r in (shape.radius, shape.inner))
            ):
                result.append(field(key, sketch, names[0], label, 2000 * radius))
    result.append(field("height", bosses[0], "D1", "拉伸深度", 1000 * shape.height))
    return result


def discover(raw, history):
    try:
        shape = nd.profile(raw)
        fields = controls(shape, history)
        if shape.holes:
            import NativeBores as bores

            try:
                fields.extend(c.param for c in bores.find(raw, history).cuts)
            except (ValueError, struct.error):
                pass
        return {**shape.summary(raw), "fields": fields}
    except (ValueError, struct.error):
        if len(raw) < 256 * 1024 and any(row["type"] == "Fillet_c" for row in history):
            try:
                shape = plate(raw)
                fields = controls(shape, history)
                check(fields)
                return {"sha": nd.digest(raw), "mm": shape.height * 1000, "fields": fields}
            except (ValueError, struct.error):
                pass
        import NativeBores as bores

        shape = bores.find(raw, history)
        return {"sha": nd.digest(raw), "mm": 0, "fields": [c.param for c in shape.cuts]}


def diameter_sketch(f, r, nr, name):
    start, end = f.find(b"moProfileFeature_c"), f.find(b"moExtrusion_c")
    check(0 < start < end)
    points = []
    for i in range(start, end - 16):
        a, b = doubles(f, i, 2)
        if abs(a) > 1e-6 and abs(b) > 1e-6 and near(math.hypot(a, b), r):
            points.append(i)
    check(len(points) == 1, "草图圆与驱动尺寸未能一一对应。")
    circle_point(f, points[0], 0, 0, r, 0, 0, nr)
    tag = name.encode("utf-16le")
    mark = b"\xff\xfe\xff" + bytes([len(tag) // 2]) + tag
    params = []
    for match in re.finditer(re.escape(mark), f[start:end]):
        i = match.end() + start
        if (
            f[i + 8 : i + 12] == b"\xff" * 4
            and f[i + 16 : i + 20] == b"\xff\xfe\xff\0"
            and near(doubles(f, i + 22, 1)[0], 2 * r)
        ):
            params.append(i + 22)
    check(len(params) == 1)
    expect(f, params, 2 * r, 2 * nr)
    # Find the actual dimension record by its four witness coordinates.
    candidates = []
    for i in range(params[0] + 8, end - 344):
        if not near(doubles(f, i, 1)[0], 2 * r):
            continue
        for offset in (16, 24):
            taps = [i + offset + 24 * j for j in range(4)]
            if similar([doubles(f, k, 1)[0] for k in taps], (-r, -r, r, r)):
                candidates.append((i, taps))
    check(len(candidates) == 1)
    i, taps = candidates[0]
    expect(f, taps[:2], -r, -nr)
    expect(f, taps[2:], r, nr)
    expect(f, (i, i + 234, i + 258), 2 * r, 2 * nr)
    for offset in (300, 316, 322, 338):
        if near(doubles(f, i + offset, 1)[0], 2 * r):
            put(f, i + offset, 2 * nr)


def planes(f, lw, old, new):
    r, nr = old.radius, new.radius
    if near(r, nr):
        return
    if old.sw24:
        # Sketch envelope and the existing D1 callout's radial offset.
        expect(f, [f.index(b"moProfileFeature_c") + 91], 2 * r, 2 * nr)
        margin = doubles(f, len(f) - 853, 1)[0]
        expect(f, [len(f) - 1505], r + margin, nr + margin)
    for i in (-1131, -1107, -934):
        sign = -1 if i == -934 else 1
        expect(f, [len(f) - old.tail + i], sign * r, sign * nr)
    for rel in (-1068, -682, -296):
        at = len(lw) - old.tail + rel
        box = list(doubles(lw, at, 10))
        for i in (3, 4, 6, 7):
            if not near(box[i], 0):
                check(near(abs(box[i]), 1.1 * r))
                box[i] = math.copysign(1.1 * nr, box[i])
        put(lw, at, *bounds(box[6:9], box[3:6]))
    # Sizes on the corresponding X/Y/Z construction planes.
    for buf, low, high in ((f, 3200, 4780), (lw, len(lw) - 880, len(lw) - 44)):
        for sign in (1, -1):
            v = sign * 1.1 * r
            ix = [p for p in range(low, high) if near(doubles(buf, p, 1)[0], v)]
            if near(old.height, 2 * r):
                if buf is f:
                    center = next(
                        (
                            k
                            for k in ((4164,) if old.sw24 else (4148, 4150, 4154, 4156, 4170))
                            if near(doubles(f, k, 1)[0], old.height / 2)
                        ),
                        None,
                    )
                    check(center is not None)
                    ix = [i for i in ix if i not in (center - 47, center - 39, center + 495, center + 503)]
                else:
                    ix = [i for i in ix if i - len(lw) + old.tail not in (-462, -454, -92, -84)]
            check(len(ix) == (6 if buf is f else 4), "基准面尺寸不唯一。")
            expect(buf, ix, v, sign * 1.1 * nr)


def edit_circle(raw, old, new, fields):
    check(
        0.0001 < new.radius < 2
        and (new.inner == 0 or new.inner > 0.00005)
        and new.inner + 0.00005 < new.radius,
        "内外圆尺寸冲突。",
    )
    check(not old.holes and new.height == old.height)
    s = geometry(raw)
    f = bytearray(s[FEATURES])
    lw = bytearray(s[LW])
    xt, tag, rest = nd.read_partition(s[BODY])
    base, extra = nd.LAYOUTS[len(xt)]
    radii = [
        ("diameter", old.radius, new.radius, (base + 32, base + 156, base + 385 + extra)),
        ("bore", old.inner, new.inner, (base + 484 + extra, base + 615 + extra, old.positions[-1] + 32)),
    ]
    for key, r, nr, positions in radii:
        if near(r, nr):
            continue
        name = next(row["name"] for row in fields if row["key"] == key)
        diameter_sketch(f, r, nr, name)
        for at in positions:
            check(near(doubles(xt, at, 1, ">")[0], r))
            put(xt, at, nr, endian=">")
    planes(f, lw, old, new)
    blocks = read_blocks(raw)
    edits = {FEATURES: f, BODY: nd.partition(xt, tag, rest), LW: lw, CONFIG: bytearray(s[CONFIG])}
    for key in ("Header2", CONFIG + "-ModelHeader"):
        edits[key] = nd.unpack(find_block(blocks, key), 1024**2)
    before = s[LW][4:84]
    for key in ("Header2", CONFIG + "-ModelHeader", LW, CONFIG):
        check(before in edits[key])
        edits[key] = bytearray(edits[key].replace(before, struct.pack("<10d", *new.box(new.height))))
    cfg = edits[CONFIG]
    count = 0
    for offset in (-743, -473, -469):
        at = len(cfg) + offset - 8
        values = doubles(cfg, at, 7)
        if not near(values[1], old.mass(old.height, 1)[1]):
            continue
        density = values[3] / values[1]
        check(0 < density < 1e7 and similar(values, old.mass(old.height, density)))
        put(cfg, at, *new.mass(new.height, density))
        count += 1
    check(count > 0)
    cached = nd.cached_profile(s[DISPLAY], old)
    edits[DISPLAY] = nd.redraw(s[DISPLAY], new, cached.height, new.height, cached).replace(
        s[DISPLAY][8:88], struct.pack("<10d", *new.box(new.height))
    )
    result = nd.rewrite(raw, edits)
    check(nd.profile(result) == new)
    return result


def change(path, raw, fields):
    history = records([path]).get(str(path))
    check(history, "当前缺少可回读草图的本机特征读取器。")
    if isinstance(fields, dict) and fields and all(k.startswith(("N", "E")) for k in fields):
        import NativeOriginal

        return NativeOriginal.change(path, raw, fields, history)
    if isinstance(fields, dict) and fields and all(k.startswith("I") for k in fields):
        import NativeImported

        check(
            not any(row.get("curves") for row in history)
            and any(row["type"] == "moMBimport_c" for row in history)
        )
        check(
            all(type(x) in (int, float) and math.isfinite(x) and 0.001 <= x < 1000 for x in fields.values())
        )
        old, new, result = NativeImported.change(raw, fields)
        return old, new, result, history
    params = discover(raw, history)["fields"]
    before = {p["key"]: p["mm"] for p in params}
    check(isinstance(fields, dict) and fields and set(fields) <= before.keys())
    check(
        all(type(x) in (int, float) and math.isfinite(x) and 0.001 <= x < 10000 for x in fields.values()),
        "请输入有效的正数尺寸。",
    )
    changed = {k: v for k, v in fields.items() if abs(v - before[k]) > 1e-8}
    check(changed, "未修改尺寸。")
    if any(key.startswith("C") for key in changed):
        check(all(key.startswith("C") for key in changed), "请先保存孔径修改，再在新标签页中修改拉伸。")
        import NativeBores as bores

        old = bores.find(raw, history)
        new = replace(
            old,
            cuts=[
                replace(cut, radius=changed[cut.param["key"]] / 2000) if cut.param["key"] in changed else cut
                for cut in old.cuts
            ],
        )
        result = bores.edit(raw, old, new)
        for src, dst in zip(old.cuts, new.cuts):
            for item in history:
                if item["number"] == src.param["feature"]:
                    if isinstance(src.holes[0].witness, tuple):
                        item["corners"] = [
                            (-dst.radius if near(x, -src.radius) else x, y) for x, y in item["corners"]
                        ]
                        continue
                    item["circles"] = [
                        (
                            index,
                            x,
                            y,
                            dst.radius
                            if any(similar((x, y), h.uv) for h in src.holes) and near(radius, src.radius)
                            else radius,
                        )
                        for index, x, y, radius in item["circles"]
                    ]
    elif "fillet" in before:
        old = plate(raw)
        new = replace(
            old,
            **{
                ("radius" if k == "hole" else k): v / (2000 if k == "hole" else 1000)
                for k, v in changed.items()
            },
        )
        result = edit_plate(raw, old, new)
    else:
        old = nd.profile(raw)
        nd.checked_tree(path, old)
        new = replace(
            old,
            height=changed.get("height", old.height * 1000) / 1000,
            radius=changed.get("diameter", old.radius * 2000) / 2000,
            inner=changed.get("bore", old.inner * 2000) / 2000,
        )
        result = raw
        if changed.keys() & {"diameter", "bore"}:
            result = edit_circle(raw, old, replace(new, height=old.height), params)
        if "height" in changed:
            result = nd.edit_part(result, nd.profile(result), new.height)
        body, _ = solid(geometry(result)[BODY])
        check(
            math.isclose(body["volume_mm3"], new.mass(new.height, 1)[1] * 1e9, rel_tol=1e-7, abs_tol=1e-6),
            "实体回读体积与新尺寸不同。",
        )
    # Compare the whole tree, including suppression, configuration, curve
    # and relation counts. Only the indicated dimensions may differ.
    for item in history:
        for dim in item["dimensions"]:
            for ctrl in params:
                if (
                    item["number"] == ctrl["feature"]
                    and dim["name"] == ctrl["name"]
                    and ctrl["key"] in changed
                ):
                    dim["value"] = changed[ctrl["key"]] / 1000
            if isinstance(new, Plate) and item["number"] == "71" and dim["name"] == "D5":
                dim["value"] = new.centers[1] + new.half
    for item in history:
        if not item.get("circles"):
            continue
        if isinstance(new, Plate):
            item["circles"] = [
                (idx, x, ny, new.radius)
                for (idx, x, y, r), ny in zip(item["circles"], new.centers, strict=True)
            ]
        elif isinstance(new, nd.Round):
            item["circles"] = [
                (idx, x, y, new.radius if near(r, old.radius) else new.inner if near(r, old.inner) else r)
                for idx, x, y, r in item["circles"]
            ]
    return old, new, result, history


def check_tree(copy, expected):
    actual = records([copy]).get(str(copy))
    check(actual is not None)
    for rows in [expected, actual]:
        for row in rows:
            if row.get("corners"):
                row["corners"] = [tuple(round(a, 11) for a in corner) for corner in row["corners"]]
            if row.get("circles"):
                row["circles"] = [tuple(round(a, 11) for a in circle) for circle in row["circles"]]
            for d in row["dimensions"]:
                d["value"] = round(d["value"], 11)
    check(actual == expected, "特征、尺寸、配置或约束数量在回读中出现意外差异。")
