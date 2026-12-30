"""Native XY rectangular extrusions cut by a sketch of independent through circles.

The fixed portions below belong only to the fingerprinted SP5 API example.
The cut uses one persistent sketch-arc ID per cylinder. Dimension names, point
references, Parasolid attributes and display face labels must agree on that ID.
"""

import math
import struct
import zlib

import SWArchive2025 as archive
import SWBody2025 as body
from SWArchive2025 import check
from SWBody2025 import integer, ptr, refs, vec


def corners(w, buf, positions, old, box):
    for at in positions:
        p = w.doubles(buf, at, 3, ">")
        keys = [j + 3 if abs(x - old[j + 3]) < 1e-12 else j + 6 for j, x in enumerate(p)]
        check(all(abs(old[k] - x) < 1e-12 for k, x in zip(keys, p)))
        w.put(buf, at, *(box[k] for k in keys), endian=">")


def local_id(i, kind):
    # Stay outside the box, its attribute table and the rollback journal.
    return 1000 + 20 * i + kind


def partition(w, data, old, box, holes):
    xt, tag, rest = w.read_partition(data)
    check(len(xt) == 9684 and xt[-4:] == b"\x00\x01\x00\x01")
    corners(
        w,
        xt,
        [
            1816,
            1908,
            1973,
            2181,
            2221,
            2261,
            2329,
            2397,
            2618,
            2658,
            3062,
            3129,
            3196,
            3263,
            3362,
            3461,
            3560,
            3659,
            3758,
            3857,
            4257,
            6517,
            6608,
            6699,
            6829,
            6920,
        ],
        old,
        box,
    )
    n = len(holes)

    # Reconnect the original box to the first/last records of the new lists.
    # Edges, curves and faces go forwards. Cap loops and attribute chains
    # prepend new entries in reverse order.
    def ref(i, slot):
        return 300 + 19 * i + slot if 0 <= i < n else 0

    for pos, was, new in [
        (3333, 107, ref(0, 0)),
        (4250, 117, ref(0, 1)),
        (5834, 156, ref(n - 1, 6)),
        (6168, 168, ref(0, 9)),
        (6172, 146, ref(n - 1, 18)),
        (6183, 168, ref(0, 9)),
        (6913, 172, ref(0, 12)),
        (7169, 169, ref(0, 10)),
        (7207, 173, ref(0, 13)),
        (9197, 221, ref(n - 1, 13)),
        (9203, 152, ref(n - 1, 10)),
    ]:
        check(xt[pos : pos + 2] == ptr(was))
        xt[pos : pos + 2] = ptr(new)
    xt[587:591] = integer(local_id(n, 0))
    # Retain every unrelated node. The first FACE now owns its type marker.
    check(xt[5812:5814] == b"\0\x0e")
    out = xt[:4305] + xt[5812:5814] + b"\xff" + xt[5814:5851] + xt[6150:6189] + xt[6305:7229]
    out += xt[7261:7309] + xt[8736:9092] + xt[9104:-4]
    # Preserve unassigned edge/face tolerance and the surface-ID namespace.
    tolerance = xt[4546:4554]
    check(tolerance == xt[6056:6064])

    def node(kind, slot, payload, items=0):
        out.extend(struct.pack(">H", kind))
        if not i and kind in (14, 31, 51) and slot in (1, 12):
            out.extend(b"\xff")
        if items:
            out.extend(integer(items))
        out.extend(ptr(ref(i, slot)) + payload)

    axis, xaxis = vec((0, 0, 1)), vec((1, 0, 0))
    for i, (x, y, r) in enumerate(holes):

        def uid(slot):
            return integer(local_id(i, slot))

        (
            low,
            top,
            high,
            bottom,
            wall_top,
            cap_bottom,
            top_loop,
            cap_top,
            top_inner,
            face,
            style,
            bottom_inner,
            surface,
            attr,
            color,
            wall_bottom,
            source,
            stamp,
            bottom_loop,
        ) = range(ref(i, 0), ref(i, 0) + 19)
        radius = struct.pack(">d", r)
        node(
            16, 0, uid(0) + ptr(0) + tolerance + refs(cap_bottom, ref(i - 1, 2) or 104, high, bottom, 0, 0, 2)
        )
        node(
            31,
            1,
            uid(1)
            + refs(0, high, bottom, ref(i - 1, 3) or 102, 0)
            + b"+"
            + vec((x, y, box[5]))
            + axis
            + xaxis
            + radius,
        )
        node(16, 2, uid(2) + ptr(0) + tolerance + refs(wall_top, low, ref(i + 1, 0), top, 0, 0, 2))
        node(
            31,
            3,
            uid(3) + refs(0, low, ref(i + 1, 1), top, 0) + b"+" + vec((x, y, 0)) + axis + xaxis + radius,
        )
        for slot, loop, opposite, edge, sense in (
            (4, top_inner, cap_top, high, b"+"),
            (5, bottom_loop, wall_bottom, low, b"+"),
            (7, top_loop, wall_top, high, b"-"),
            (15, bottom_inner, cap_bottom, low, b"-"),
        ):
            fin = ref(i, slot)
            node(17, slot, refs(0, loop, fin, fin, 0, opposite, edge, 0, 0) + sense)
        node(15, 6, uid(6) + refs(0, cap_top, 88, ref(i - 1, 6) or 53))
        node(15, 8, uid(8) + refs(0, wall_top, face, 0))
        prev, nxt = ref(i - 1, 9) or 115, ref(i + 1, 9)
        node(
            14,
            9,
            uid(9)
            + ptr(style)
            + tolerance
            + refs(nxt, prev, bottom_inner, 6, surface)
            + b"-"
            + refs(0, 0, nxt, prev, 47),
        )
        node(81, 10, uid(10) + refs(29, face, attr, 0, ref(i - 1, 10) or 174, ref(i + 1, 10), color), 1)
        node(15, 11, uid(11) + refs(0, wall_bottom, face, top_inner))
        node(
            51,
            12,
            uid(12)
            + refs(0, face, ref(i + 1, 12), ref(i - 1, 12) or 159, 0)
            + b"+"
            + vec((x, y, 0))
            + axis
            + radius
            + xaxis,
        )
        node(
            81,
            13,
            uid(13) + refs(35, face, 0, style, ref(i - 1, 13) or 200, ref(i + 1, 13), 0, 0, source, stamp),
            4,
        )
        node(82, 14, xt[9100:9104], 1)
        node(82, 16, xt[7349:7365] + integer(5 + i) + xt[7369:7377], 7)
        node(82, 17, integer(334 + i) + integer(0), 2)
        node(15, 18, uid(18) + refs(0, cap_bottom, 115, ref(i - 1, 18) or 113))
    out.extend(xt[-4:])
    length, dtag, size, count = struct.unpack_from("<I16sII", rest, 4)
    delta = bytearray(zlib.decompress(rest[32 : 32 + count]))
    check(len(delta) == size == 4668)
    corners(w, delta, [2240, 2289, 2362, 2533], old, box)
    return w.partition(out, tag, rest[:4] + w.partition(delta, dtag, rest[4 + length :]))


def short(record, pos, value):
    check(0 <= value < 65535)
    struct.pack_into("<H", record, pos, value)


def number(record, pos, value):
    struct.pack_into("<I", record, pos, value)


def sketch(w, f, old, box, holes):
    """Serialize point pairs, circle handles, driving dimensions and their
    annotations. MFC's first object of each class carries a class declaration;
    the following objects reference the class by its archive slot.
    """
    n = len(holes)
    d = n - 5
    check(len(f) == 27583 and f[13620:13631] == b"sgCircleDim")
    x, y, h = box[3:6]
    a, b = box[6:8]
    for pos, u, v in [(6294, a, y), (6472, x, b), (6634, a, b), (6796, x, y), (10177, x, b), (10201, x, b)]:
        w.put(f, pos, u, v)
    for pos in (9146, 27297):
        w.put(f, pos, *box[:3], box[9] * 2)
    for pos in (10145, 10217, 10705, 10729, 25659, 25721, 26230):
        w.put(f, pos, h)
    for pos in (10543, 10567, 25770, 26359):
        w.put(f, pos, -h)
    rise = 0.1 * (x - a)
    w.put(f, 9787, x + rise, b + 0.0001, h / 2)
    w.put(f, 10374, -x)
    w.put(f, 10390, -b)
    w.put(f, 10463, rise)
    u, v = (x - a) * 0.05, (y - b) * 0.05
    w.put(f, 25643, a - u, y + v)
    w.put(f, 25787, x + u, a - u, y + v, b - v)
    w.put(f, 26214, a, b)
    # Each hole adds one additional point-to-arc handle, two sets of
    # dimension references, an annotation and an entity-link record.
    for at in (24821, 24961, 25101, 27187):
        short(f, at, archive.word(f, at) + 15 * d)
    result = f[:11515] + struct.pack("<H", 2 * n)
    for i, (cx, cy, r) in enumerate(holes):
        row = f[11517:11826] if i == 0 else f[11826:12120]
        number(row, 8, 2 * i + 2)
        number(row, 150, 2 * i + 1)
        w.put(row, 78, cx, cy)
        w.put(row, 220, cx + r, cy)
        if i:
            short(row, 242, i)
        result.extend(row)
    result.extend(f[13002:13016] + struct.pack("<H", n))
    for i in range(n):
        row = f[13018:13130] if not i else f[13130:13242]
        number(row, 4, 5 + i)
        number(row, 8, i + 1)
        short(row, 76, 2 * i + 1)
        short(row, 78, 2 * i + 1)
        short(row, 96, 2 * i)
        result.extend(row)
    result.extend(f[13578:13612] + struct.pack("<H", 2 * n))
    for i, (_, _, r) in enumerate(holes):
        title = ("D" + str(i + 1)).encode("utf-16le")
        for side in range(2):
            first = i == 0 and side == 0
            row = f[13614:13788] if first else f[13932 + 144 * side : 14076 + 144 * side]
            shift = 15 if first else 0
            if not first:
                short(row, 0, 0x8000 + 264 + d)
                short(row, 96, 0x8000 + 269 + d)
            # The first member is the pre-solve value, the second the drive.
            w.put(row, 40 + shift, 2 * r)
            number(row, 51 + shift, 32 + 2 * i + side)
            short(row, 86 + shift, i)
            row[13 + shift : 18 + shift] = bytes([len(title) // 2]) + title
            result.extend(row)
    result.extend(f[15084:15108] + struct.pack("<H", n))
    for i, (cx, cy, r) in enumerate(holes):
        row = f[15110:16696] if not i else f[16696:18233]
        at = len(row) - 782
        if i:
            short(row, 0, 0x8000 + 317 + 11 * d)
            short(row, 558, 0x8000 + 319 + 11 * d)
        number(row, at - (716 if i else 741), 2 * n + 1 + 2 * i)
        number(row, at - 86, 2 * i + 1)
        w.put(row, at - (329 if i else 354), cx + 1.4 * r, cy + 1.4 * r, h + 0.0001)
        for off in [0, 258, 300, 316]:
            w.put(row, at + off, 2 * r)
        for off in (16, 64):
            w.put(row, at + off, cx, cy)
        result.extend(row)
    result.extend(f[22844:22860] + struct.pack("<4I", n + 5, 2 * n + 1, 1, n + 1))
    result.extend(f[22876:23046] + struct.pack("<II", n, n))
    for i in reversed(range(n)):
        row = f[23054:23122]
        number(row, 4, 5 + i)
        number(row, 10, i)
        number(row, 14, n + 1)
        number(row, 30, n)
        number(row, 34, n)
        result.extend(row)
    # Sketch2's support plane also stores a compressed Parasolid snapshot
    # of the boss. Refresh its geometry and both enclosing byte counts.
    length, tag, size, count = struct.unpack_from("<I16sII", f, 23404)
    snapshot = bytearray(zlib.decompress(f[23432 : 23432 + count]))
    check(size == len(snapshot) == 2331 and length == 1252)
    corners(w, snapshot, [651, 743, 808, 1067, 1107, 1147, 1451, 1518, 1585], old, box)
    cache = w.partition(snapshot, tag, b"")
    result.extend(f[23394:23399] + struct.pack("<IB", len(cache) + 5, 0) + cache + f[24656:])
    return result


def classify(item, assembly):
    """Require all six support planes, one inner ring per end and exact analytical bores."""
    if item["kind"] != "polyhedron" or item.get("faceted") or not item.get("cylinders"):
        return None
    low, high = item["low"], item["high"]
    if not assembly and abs(low[2]) > 1.0e-7:
        return None
    holes = []
    for c in item["cylinders"]:
        x, y, z = c["start"]
        r = c["radius"]
        if not (
            0 < r
            and all(a + r < v < b - r for a, v, b in zip(low, (x, y), high))
            and math.dist((x, y), c["end"][:2]) < 1.0e-7
            and math.dist(sorted((z, c["end"][2])), [low[2], high[2]]) < 1.0e-7
        ):
            return None
        if any(math.hypot(x - a, y - b) <= r + t for a, b, t in holes):
            return None
        holes.append((x, y, r))
    n = len(holes)
    if 300 + 19 * n >= 32767:
        return None
    vertices, faces, _, rings = body.geometry(item, False)
    if len(faces) != 6 + n or len(rings) != 2 * n:
        return None
    ordered = [None] * (6 + n)
    seen = set()
    for face in faces:
        normal, loops, _ = face
        if len(normal) == 4:
            (x, y, _), axis, r, outer = normal
            if outer:
                return None
            k = 6 + next(
                (j for j, p in enumerate(holes) if math.dist(p, (x * 1000, y * 1000, r * 1000)) < 1e-7), n
            )
            if k == 6 + n:
                return None
        else:
            a = max(range(3), key=lambda j: abs(normal[j]))
            up = normal[a] > 0
            if abs(normal[a]) < 1 - 1.0e-12 or list(map(len, loops)) != ([4] + [1] * n if a == 2 else [4]):
                return None
            k = ((0, 2), (1, 3), (5, 4))[a][up]
            for j in loops[0]:
                p = vertices[j]
                if j < 0 or abs(p[a] * 1000 - (high if up else low)[a]) > 1e-7:
                    return None
                if any(min(abs(v * 1000 - u), abs(v * 1000 - t)) > 1e-7 for v, u, t in zip(p, low, high)):
                    return None
                seen.add(j)
        if ordered[k] is not None:
            return None
        ordered[k] = face
    if len(seen) != 8 or None in ordered:
        return None
    return dict(item, kind="plate", holes=holes, mesh=(vertices, ordered))


def face_tail(w, tail, i, box, holes):
    """Refresh edge references, picking IDs, bounds and surface history."""
    cap = i in (4, 5)
    if i < 4:
        lo, hi = list(box[6:9]), list(box[3:6])
        axis = i % 2
        if i < 2:
            hi[axis] = lo[axis]
        else:
            lo[axis] = hi[axis]
        w.put(tail, 12, *w.bounds(lo, hi))
        return tail
    if cap:
        z = box[5] if i == 4 else box[8]
        lo, hi = (*box[6:8], z), (*box[3:5], z)
        perimeter = [13, 10, 4, 7] if i == 4 else [49, 45, 53, 57]
        edges = perimeter + [local_id(j, 2 if i == 4 else 0) for j in range(len(holes))]
    else:
        x, y, r = holes[i - 6]
        lo, hi = (x - r, y - r, box[8]), (x + r, y + r, box[5])
        edges = [local_id(i - 6, 0), local_id(i - 6, 2)]
        # Cylinder surface parameters in the display selector.
        w.put(tail, 232, x, y, 0.0)
        w.put(tail, 280, r)
    w.put(tail, 12, *w.bounds(lo, hi))
    count = archive.uint(tail, 296)
    marker = tail.index(b"\xff\xfe\xff", 300)
    after = marker + 4 + 2 * tail[marker + 3]
    second = tail.index(b"\xff\xfe\xff", after)
    check(count == (9 if cap else 2) and archive.uint(tail, after + 2) == count)
    if not cap:
        number(tail, second - 8, local_id(i - 6, 9))
        name = tail[marker + 4 : after].decode("utf-16le")
        check(",31,5," in name)
        value = name.replace(",31,5,", f",31,{i - 1},")
        tail[second + 3 : second + 4 + 2 * len(name)] = bytes([len(value)]) + value.encode("utf-16le")
        tail[marker + 3 : after] = bytes([len(value)]) + value.encode("utf-16le")
        shift = 2 * (len(value) - len(name))
        after += shift
    number(tail, after + 2, len(edges))
    desc = bytearray()
    for j, edge in enumerate(edges):
        at = after + 6 + 28 * (j if not cap else 0)
        row = tail[at : at + 28]
        number(row, 4, edge)
        desc.extend(row)
    tail[after + 6 : after + 6 + 28 * count] = desc
    values = bytearray()
    for j, edge in enumerate(edges):
        flag = 47951 if cap and j < 4 else 47967 if cap else 48032 if not j else 47967
        values.extend(struct.pack("<II", edge, flag))
    number(tail, 296, len(edges))
    tail[300 : 300 + 8 * count] = values
    return tail


def display(w, d, mesh, offset, box, holes):
    vertices, faces = mesh
    local = [tuple(x - t for x, t in zip(p, offset)) for p in vertices]
    tables = list(w.iter_tables(bytes(d)))
    check(len(tables) == 11 and tables[0].start == 5504 and tables[6].end == 29048)
    result = d[:5464]
    short(result, 5436, len(faces))
    for i, (normal, _, tris) in enumerate(faces):
        src = min(6, i)
        t = tables[src]
        if i:
            result.extend(d[t.start - 42 : t.start - 40])
        if len(normal) == 4:
            center, axis, r, outer = normal
            normal = (tuple(x - t for x, t in zip(center, offset)), axis, r, outer)
        body.append_triangles(result, d[t.start - 32 : t.start], local, normal, tris)
        tail = d[t.end : tables[src + 1].start - 42]
        result.extend(face_tail(w, tail, i, box, holes))
    for at, (a, b) in zip((41089, 41335, 41585), ((0, 1), (0, 2), (2, 1))):
        w.put(
            d,
            at,
            *(
                v
                for j in (a, b)
                for v in (0.55 * (box[j + 3] - box[j + 6]), -0.55 * (box[j + 3] - box[j + 6]))
            ),
        )
    return result + d[40056:]


def write(w, folder, item, assembly, filename):
    doc, s = w.sample(folder, "drill")
    low, high = [tuple(x / 1000 for x in item[k]) for k in ("low", "high")]
    offset = ((low[0] + high[0]) / 2, (low[1] + high[1]) / 2, low[2]) if assembly else (0.0, 0.0, 0.0)
    box = w.bounds([x - t for x, t in zip(low, offset)], [x - t for x, t in zip(high, offset)])
    holes = [(x / 1000 - offset[0], y / 1000 - offset[1], r / 1000) for x, y, r in item["holes"]]
    old = w.model_bounds(s, box)
    w.ref_planes(s, "box", box)
    s[w.BODY] = partition(w, s[w.BODY], old, box, holes)
    s[w.FEATURES] = sketch(w, s[w.FEATURES], old, box, holes)
    s[w.DISPLAY] = display(w, s[w.DISPLAY], item["mesh"], offset, box, holes)
    w.part_name(s, filename)
    d = bytes(s[w.DISPLAY])
    tables = list(w.iter_tables(d))
    check(len(tables) == 6 + len(holes))
    view = w.mesh_from_tables(d, tables)
    w.thumbnail(s, [(view, (0.0, 0.0, 0.0))])
    data = archive.pack(doc, s)
    back = w.read_document_bytes(data).streams()
    check(back == s)
    xt = w.read_partition(back[w.BODY])[0]
    low = w.doubles(xt, 1973, 3, ">")
    top = w.doubles(xt, 2221, 3, ">")
    # Reconcile the independent sketches and solid via serialized identifiers.
    # Do not silently accept equal volumes with swapped radii or shifted holes.
    f = back[w.FEATURES]
    mark = f.index(b"sgCircleDim")
    check(archive.word(f, mark - 8) == 2 * len(holes))
    check(archive.word(f, f.index(b"moDisplayRadialDim_c") - 8) == len(holes))
    sk = f.index("Sketch2".encode("utf-16le"))
    cursor = mark
    pos = 0
    areas = []
    for j, (x, y, r) in enumerate(holes):
        center = sk + (253 if not j else 562 + 294 * (j - 1))
        check(math.dist(w.doubles(f, center, 2), (x, y)) < 1e-10)
        check(abs(math.dist(w.doubles(f, center + 142, 2), (x, y)) - r) < 1e-10)
        title = f"D{j + 1}".encode("utf-16le")
        token = b"\xff\xfe\xff" + bytes([len(title) // 2]) + title
        cursor = f.index(token, f.index(token, cursor) + len(token)) + len(token)
        check(archive.word(f, cursor + 68) == j)
        diameter = w.doubles(f, cursor + 22, 1)[0]
        for k, z in ((1, top[2]), (3, low[2])):
            prefix = (
                b"\0\x1f"
                + (b"\xff" if j == 0 and k == 1 else b"")
                + ptr(300 + 19 * j + k)
                + integer(local_id(j, k))
            )
            pos = xt.index(prefix, pos) + len(prefix) + 11
            check(math.dist(w.doubles(xt, pos, 3, ">"), (x, y, z)) < 1e-10)
            radius = w.doubles(xt, pos + 72, 1, ">")[0]
            check(radius == r and diameter == 2 * radius)
        areas.append(math.pi * radius**2)
    vol = ((box[3] - box[6]) * (box[4] - box[7]) - math.fsum(areas)) * abs(top[2] - low[2])
    w.require(math.isclose(vol * 1e9, item["volume"], rel_tol=1.0e-8), "多孔零件体积回读不符。")
    mesh = w.read_saved_mesh(w.read_blocks(data))
    w.verify_mesh(mesh, box, "plate", 0)
    return data, box, offset, mesh, d
