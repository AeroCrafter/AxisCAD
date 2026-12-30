"""SP5 feature-bearing layouts. All offsets refer to fingerprinted local samples.

Recognise the analytic topology before reusing persistent face identities.
No feature is derived from the private design history or an assembly preview.
"""

import math
import struct
import zlib

import SWArchive2025 as archive
import SWBody2025 as body
import SWCoincidence2025 as mates
import SWDrill2025 as drill
import SWPrism2025


def drilled(item, assembly):
    if item["kind"] != "polyhedron" or item.get("faceted") or len(item.get("cylinders", [])) != 1:
        return None
    low, high = item["low"], item["high"]
    if not assembly and min(abs(low[2]), abs(high[2])) > 1.0e-7:
        return None
    c = item["cylinders"][0]
    x, y, z = c["start"]
    r = c["radius"]
    if not (
        0 < r
        and all(a + r < v < b - r for a, v, b in zip(low, (x, y), high))
        and math.dist(c["start"][:2], c["end"][:2]) < 1e-7
        and math.dist(sorted((z, c["end"][2])), [low[2], high[2]]) < 1e-7
    ):
        return None
    # A single bore is insufficient evidence. Also require precisely six
    # rectangular planar regions with one circular inner wire in each cap.
    vertices, faces, _, circles = body.geometry(item, False)
    if len(faces) != 7 or len(circles) != 2 or faces[-1][0][3]:
        return None
    corners = set()
    axes = set()
    for normal, loops, _ in faces[:-1]:
        axis = max(range(3), key=lambda i: abs(normal[i]))
        up = normal[axis] > 0
        if abs(normal[axis]) < 1 - 1e-12 or list(map(len, loops)) != ([4, 1] if axis == 2 else [4]):
            return None
        axes.add((axis, up))
        for i in loops[0]:
            p = vertices[i]
            if i < 0 or abs(p[axis] * 1000 - (high if up else low)[axis]) > 1e-7:
                return None
            if any(min(abs(v * 1000 - a), abs(v * 1000 - b)) > 1e-7 for v, a, b in zip(p, low, high)):
                return None
            corners.add(i)
    if len(corners) != 8 or len(axes) != 6:
        return None
    return dict(item, kind="plate", bore=(x, y, r))


def plan(w, folder, job):
    items = list(job["parts"])
    allow = (folder / w.SAMPLES["plate"][0]).is_file()
    circles = (folder / w.SAMPLES["drill"][0]).is_file()
    for i, item in enumerate(items):
        if item.get("recipe"):
            w.require(job.get("design") and item["kind"]=="profile")
            continue
        if item.get("rounds") and not item.get("program"):
            raise ValueError("未能将曲边和圆角的源操作关联，请另存工程或选择分面。")
        if "program" in item:
            from SWProgram2025 import Program
            w.require(isinstance(item["program"], Program))
            continue
        w.require(item["kind"] in ("box", "cylinder", "tube", "polyhedron"))
        if not job.get("links"):
            if circles:
                items[i] = drill.classify(item, job["assembly"]) or item
            if allow and items[i] is item:
                items[i] = drilled(item, job["assembly"]) or item
            if items[i] is item:
                items[i] = SWPrism2025.identify(item, job["assembly"]) or item
    count = job.get("mateCount", 0)
    contacts = []
    if job["assembly"] and count and (folder / w.SAMPLES["contact"][0]).is_file():
        # Even in geometry-only mode, never invent a relation for a missing
        # reference, or publish half a constraint network as a solved design.
        for link in job.get("nativeContacts", []):
            pair = mates.selected(items, link)
            if pair is not None and pair.kind == 5 and not (folder / w.SAMPLES["distance"][0]).is_file():
                w.require(
                    not job.get("strict"),
                    "缺少 SP5 距离配合样件 frequency_16.sldasm。请重新选择 samples/tutorial。",
                )
                break
            if pair is None:
                break
            contacts.append(pair)
        if len(contacts) != count:
            contacts = []
    if job.get("strict"):
        w.require(not job.get("links"), "原生记录检查不允许宏。")
        w.require(
            all(item["kind"] != "polyhedron" for item in items),
            "当前形状需要导入实体。请检查 SP5 样件，或取消特征树检查以保留几何。",
        )
        w.require(
            count == len(contacts),
            f"{count} 条配合中有未支持的原生记录，未保存。支持水平端面重合、平行及距离，矩形拉伸的侧面重合、平行及垂直，圆柱或圆管的同心配合。",
        )
    return items, contacts


def partition(w, data, old, box, bore):
    xt, tag, rest = w.read_partition(data)
    w.require(len(xt) == 7401 and len(rest) == 1790)

    def corners(buf, points):
        for p in points:
            src = w.doubles(buf, p, 3, ">")
            dest = []
            for j, val in enumerate(src):
                index = j + 3 if abs(val - old[j + 3]) < 1e-12 else j + 6
                w.require(abs(val - old[index]) < 1e-12)
                dest.append(box[index])
            w.put(buf, p, *dest, endian=">")

    corners(
        xt,
        [
            1821,
            1913,
            1978,
            2186,
            2226,
            2266,
            2334,
            2402,
            2623,
            2663,
            3067,
            3134,
            3201,
            3268,
            3367,
            3466,
            3565,
            3664,
            3763,
            3830,
            3929,
            4310,
            4516,
            4607,
        ],
    )
    w.put(xt, 4441, box[5], endian=">")
    w.put(xt, 4899, box[8], endian=">")
    x, y, r = bore
    for at, z in [(4975, box[8]), (5305, box[5]), (5404, box[8])]:
        w.put(xt, at, x, y, z, endian=">")
    for at in (5023, 5377, 5476):
        w.put(xt, at, r, endian=">")
    length, delta_tag, size, count = struct.unpack_from("<I16sII", rest, 4)
    delta = bytearray(zlib.decompress(rest[32 : 32 + count]))
    w.require(len(delta) == size == 3450)
    corners(delta, [1527, 1576, 2012])
    w.put(delta, 1665, box[8], endian=">")
    rollback = rest[:4] + w.partition(delta, delta_tag, rest[4 + length :])
    return w.partition(xt, tag, rollback)


def features(w, s, box, bore):
    f = s[w.FEATURES]
    w.require(len(f) == 19157 and b"moICE_c" in f and b"moExtrusion_c" in f)
    x, y, top = box[3:6]
    left, bottom, base = box[6:9]
    h = top - base
    # Sketch1, blind boss and through-all cut. The reference part grows
    # downwards from XY. A standalone, upward extrusion reverses both ends.
    for at, a, b in ((8506, left, y), (8684, x, bottom), (8846, left, bottom), (9008, x, y)):
        w.put(f, at, a, b)
    for at in (11322, 11548, 18665, 18885):
        w.put(f, at, *box[:3], box[9] * 2)
    up = top > 1e-10
    for at, reverse, end in [(11779, 1, 0), (19017, 0, 1)]:
        w.require(struct.unpack_from("<HIIIHII", f, at) == (0, 1, 0, reverse, 0, end, 0))
        struct.pack_into("<I", f, at + 10, reverse ^ int(up))
    for at in (12613, 13011, 13035, 13173, 13197):
        w.put(f, at, h)
    for at in (12645, 12669):
        w.put(f, at, x, bottom)
    w.put(f, 12685, h if up else -h)
    shift = (x - left) * 0.1
    w.put(f, 12255, x + shift, bottom + 0.0001, box[2])
    w.put(f, 12842, -x)
    w.put(f, 12858, -bottom)
    w.put(f, 12931, shift)
    # Sketch2 contains a centre and a separate point on the circle.
    cx, cy, r = bore
    u, v = (b - a for a, b in zip(w.doubles(f, 14063, 2), w.doubles(f, 14205, 2)))
    scale = r / math.hypot(u, v)
    w.put(f, 14063, cx, cy)
    w.put(f, 14205, cx + u * scale, cy + v * scale)
    for i, (a, b) in enumerate(((0, 1), (0, 2), (2, 1))):
        lo = [0.0] * 3
        hi = [0.0] * 3
        for j in (a, b):
            half = 0.55 * (box[j + 3] - box[j + 6])
            lo[j], hi[j] = box[j] - half, box[j] + half
        plane = w.bounds(lo, hi)
        w.put(s[w.LW], (341, 735, 1133)[i], *plane)
        point = [[lo[0], hi[1], 0.0], [lo[0], 0.0, lo[2]], [0.0, hi[1], hi[2]]][i]
        w.put(f, (5474, 5993, 6571)[i], *point)
        w.put(f, (5668, 6234, 6804)[i], *plane[:3])
        extent = [v for j in (a, b) for v in (hi[j] - box[j], lo[j] - box[j])]
        w.put(f, (5621, 6187, 6757)[i], *extent)
        w.put(s[w.DISPLAY], (15755, 16001, 16251)[i], *extent)
        if i == 0:
            w.put(f, 16973, *point)
            w.put(f, 17117, hi[0], lo[0], hi[1], lo[1])


def display(w, d, old, box, bore):
    tables = list(w.iter_tables(bytes(d)))
    w.require(len(tables) == 7)
    cx, cy, r = bore
    ox, oy = w.doubles(d, 14102, 2)
    original = w.doubles(d, 14370, 1)[0]
    for i, t in enumerate(tables):
        start, n = t.descriptors[1]
        for at in range(start, start + 12 * n, 12):
            x, y, z = struct.unpack_from("<3f", d, at)
            if abs(math.hypot(x - ox, y - oy) - original) < 1.0e-7:
                x, y = cx + (x - ox) * r / original, cy + (y - oy) * r / original
            else:
                x, y = (
                    box[j + 3] if abs(old[j + 3] - v) < 1e-7 else box[j + 6] for j, v in enumerate((x, y))
                )
            struct.pack_into("<3f", d, at, x, y, box[5] if z > old[2] else box[8])
        lo, hi = list(box[6:9]), list(box[3:6])
        if i == 6:
            lo[:2], hi[:2] = [cx - r, cy - r], [cx + r, cy + r]
        else:
            fixed = w.doubles(d, t.end + 12, 10)
            for j in range(3):
                if fixed[j + 3] == fixed[j + 6]:
                    hi[j] = lo[j] = box[j + 3] if fixed[j + 3] == old[j + 3] else box[j + 6]
        w.put(d, t.end + 12, *w.bounds(lo, hi))
        # Point records are length-tagged triples. Include zeros on the
        # XY plane when moving the reference body's upper face.
        points = (
            (432, 460, 488, 516)
            if i < 4
            else (466, 494, 522, 550)
            if i == 4
            else (438, 466, 522, 550)
            if i == 5
            else ()
        )
        for displacement in points:
            at = t.end + displacement
            mapped = []
            for j, v in enumerate(w.doubles(d, at, 3)):
                k = j + 3 if abs(v - old[j + 3]) < 1.0e-7 else j + 6
                w.require(abs(v - old[k]) < 1.0e-7)
                mapped.append(box[k])
            w.put(d, at, *mapped)
    w.put(d, 14322, cx, cy, box[8])
    w.put(d, 14370, r)


def plate(w, folder, item, assembly, filename):
    if "holes" in item:
        return drill.write(w, folder, item, assembly, filename)
    doc, s = w.sample(folder, "plate")
    low, high = [tuple(x / 1000 for x in item[k]) for k in ("low", "high")]
    shift = ((low[0] + high[0]) / 2, (low[1] + high[1]) / 2, high[2]) if assembly else (0.0, 0.0, 0.0)
    box = w.bounds([x - y for x, y in zip(low, shift)], [x - y for x, y in zip(high, shift)])
    cx, cy, r = item["bore"]
    bore = (cx / 1000 - shift[0], cy / 1000 - shift[1], r / 1000)
    old = w.model_bounds(s, box)
    s[w.BODY] = partition(w, s[w.BODY], old, box, bore)
    features(w, s, box, bore)
    display(w, s[w.DISPLAY], old, box, bore)
    w.part_name(s, filename)
    d = bytes(s[w.DISPLAY])
    view = w.mesh_from_tables(d, list(w.iter_tables(d)))
    w.thumbnail(s, [(view, (0.0, 0.0, 0.0))])
    data = archive.pack(doc, s)
    back = w.read_document_bytes(data).streams()
    w.require(back == s)
    xt, _, _ = w.read_partition(back[w.BODY])
    a, b = w.doubles(xt, 1978, 3, ">"), w.doubles(xt, 2663, 3, ">")
    h = a[2] - b[2]
    radius = w.doubles(xt, 5023, 1, ">")[0]
    w.require(
        abs(w.doubles(xt, 4441, 1, ">")[0] - a[2]) < 1e-12
        and abs(w.doubles(xt, 4899, 1, ">")[0] - b[2]) < 1e-12,
        "端面与顶点位置不一致。",
    )
    f = back[w.FEATURES]
    end = f.index(b"moEndSpec_c") + len(b"moEndSpec_c")
    depth = f.index("D1".encode("utf-16le"), end) + 26
    w.require(
        abs(w.doubles(f, depth, 1)[0] - h) < 1e-12 and struct.unpack_from("<I", f, len(f) - 124)[0] == 1,
        "拉伸深度或切除类型回读不符。",
    )
    # A highly eccentric circle can fold a fixed display triangle even
    # when the analytic part is valid. Reject a reversed cap explicitly.
    for i, t in enumerate(w.iter_tables(d)):
        if i not in (4, 5):
            continue
        cap = w.mesh_from_tables(d, [t])
        for tri in cap.triangles:
            u, v, q = (cap.vertices[j] for j in tri)
            area = (v[0] - u[0]) * (q[1] - u[1]) - (q[0] - u[0]) * (v[1] - u[1])
            w.require(area * (1 if i == 5 else -1) > 0, "通孔位置超出原生显示网格范围。")
    volume = ((b[0] - a[0]) * (a[1] - b[1]) - math.pi * radius**2) * h
    w.require(
        math.isclose(volume * 1e9, item["volume"], rel_tol=1e-8)
        and math.dist(w.doubles(xt, 4975, 2, ">"), bore[:2]) < 1e-10,
        "通孔体积或孔位回读不符。",
    )
    mesh = w.read_saved_mesh(w.read_blocks(data))
    w.verify_mesh(mesh, box, "plate", 0.0)
    return data, box, shift, mesh, d
