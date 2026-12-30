"""Native straight-sided sketches and blind extrusions in SP5.

The reference part provides the document settings and schema. Construct the
vertices, contour links, feature identities and solid from the accepted model.
"""

import math
import struct
import zlib

import SWArchive2025 as storage
import SWBody2025 as body
from SWArchive2025 import check, word
from SWBody2025 import integer, ptr, refs


def prefix(seed, plane, line, point, edge, vertex, attr, n):
    check(len(seed) == 6514 and seed[303:305] == b"\x00\x0c")
    result = bytearray(seed[:1702])
    result[587:591] = integer(1000 + attr + 7 * n)
    result[640:646] = refs(plane, line, point)
    result[650:656] = refs(10, edge, vertex)
    # Retain body attributes, but redirect the three face attribute lists to
    # their new heads. The first integer array carries the XT schema marker.
    meta = bytearray(seed[6061:6510])
    meta[47:51] = refs(attr + 3 * n - 1, attr + 2 * n - 1)
    meta[59:61] = ptr(attr + n - 1)
    meta[356:356] = b"\xff"
    return result + meta


def face_id(i, n):
    return integer(1 if i == n - 2 else 43 if i == n - 1 else 1200 + i)


def attributes(out, seed, attr, face, n, i, owners=None):
    # Lists contain a display attribute, a persistent face ID and the feature
    # stamp. Lateral faces refer to their generating sketch line.
    a = attr + i
    field = attr + 3 * n + 4 * i

    def link(index, definition, prev, nxt, fields):
        out.extend(b"\x00\x51" + integer(len(fields)) + ptr(index) + integer(1000 + index))
        out.extend(
            refs(
                definition, face + i, nxt, prev, index - 1 if i else 0, index + 1 if i + 1 < n else 0, *fields
            )
        )

    def values(ref, raw):
        out.extend(b"\x00\x52" + integer(len(raw) // 4) + ptr(ref) + raw)

    link(a, 21, 0, a + n, [field])
    link(a + n, 31, a, a + 2 * n, [0, 0, field + 1, field + 2])
    link(a + 2 * n, 33, a + n, 0, [field + 3, 0, 0])
    values(field, seed[5144:5148])
    cap = i >= n - 2
    key = [40, 24, 1298483671, 0, int(i == n - 2), 0] if cap else [74, 24, 1298483671, 0, i + 1]
    if owners:
        key = owners[i].key
    values(field + 1, b"".join(integer(num) for num in key))
    values(field + 2, integer(i - 19200 - n) + integer(0))
    values(field + 3, seed[5308:5332])


def identify(item, assembly):
    if item["kind"] != "polyhedron" or item.get("faceted") or item.get("cylinders"):
        return None
    if not assembly and abs(item["low"][2]) > 1e-7:
        return None
    vertices, faces, _, _ = body.geometry(item, False)
    lower, upper = item["low"][2] / 1000, item["high"][2] / 1000
    if upper - lower < 1.0e-6:
        return None
    caps = {}
    walls = {}
    for face in faces:
        normal, loops, _ = face
        if abs(normal[2]) > 1.0 - 1.0e-12:
            up = normal[2] > 0
            if up in caps or any(
                abs(vertices[k][2] - (upper if up else lower)) > 1.0e-10 for loop in loops for k in loop
            ):
                return None
            caps[up] = face
        elif abs(normal[2]) < 1.0e-10 and len(loops) == 1 and len(loops[0]) == 4:
            top = frozenset(i for i in loops[0] if abs(vertices[i][2] - upper) < 1.0e-10)
            if len(top) != 2 or top in walls:
                return None
            walls[top] = face
        else:
            return None
    if len(caps) != 2 or not (3 <= len(walls) <= 1000):
        return None
    loops = caps[True][1]
    if len(loops) != len(caps[False][1]):
        return None
    offset = (
        tuple((a + b) / 2000 for a, b in zip(item["low"], item["high"]))[:2] + (lower,)
        if assembly
        else (0.0, 0.0, 0.0)
    )
    local = [body.sub(p, offset) for p in vertices]
    ordered = []
    contours = []
    for loop in loops:
        points = [local[i][:2] for i in loop]
        contours.append(points)
        for a, b in zip(loop,loop[1:]+loop[:1]):
            wall = walls.pop(frozenset((a, b)), None)
            if wall is None:
                return None
            base = [i for i in wall[1][0] if i not in (a, b)]
            if any(abs(vertices[j][2] - lower) > 1e-10 for j in base):
                return None
            if any(min(math.dist(vertices[k][:2], vertices[j][:2]) for j in base) > 1e-10 for k in (a, b)):
                return None
            ordered.append(wall)
    if walls:
        return None
    ordered.extend((caps[True], caps[False]))
    return dict(item, kind="profile", mesh=(local, ordered), contours=contours, offset=offset)


class Journal:
    """Mirror the created XT nodes in the SP5 boss rollback journal.

    The world and schema definitions survive rollback. The body, topology,
    geometry and all their attribute records belong to this extrusion.
    """

    face_id = staticmethod(face_id)

    def __init__(self,owners=None):
        self.owners=owners
        self.entries = {}

    def node(self, kind, index):
        check(index not in self.entries)
        self.entries[index] = kind

    def prefix(self, seed, plane, line, point, edge, vertex, attr, n):
        for i, k in [
            (2, 12),
            (4, 81),
            (5, 70),
            (36, 81),
            (37, 82),
            (38, 74),
            (170, 98),
            (172, 83),
            (173, 83),
        ]:
            self.node(k, i)
        for i in range(160, 167):
            self.node(81, i)
        for i in [167, 168, 169, 171]:
            self.node(82, i)
        return prefix(seed, plane, line, point, edge, vertex, attr, n)

    def attributes(self, out, seed, attr, face, n, i):
        for k in range(3):
            self.node(81, attr + k * n + i)
        for k in range(4):
            self.node(82, attr + 3 * n + 4 * i + k)
        attributes(out, seed, attr, face, n, i, self.owners)

    def encode(self, w, rest):
        length, tag, size, count = struct.unpack_from("<I16sII", rest, 4)
        delta = bytearray(zlib.decompress(rest[32 : 32 + count]))
        check(len(rest) == 677 and len(delta) == size == 1112 and delta[740:744] == b"\x00\x01\x00\x00")
        # Keep metadata order for the retained nodes. New topology precedes
        # the old world snapshot and four transaction object references.
        pairs = [struct.unpack_from(">HH", delta, p) for p in range(148, 740, 4)]
        table = bytearray()
        for ref, k in pairs:
            if ref - 1 in self.entries:
                check(self.entries[ref - 1] == k)
                table += ptr(ref - 1) + struct.pack(">H", k)
        high = max(self.entries)
        for i, k in self.entries.items():
            if i >= 200:
                table += ptr(i) + struct.pack(">H", k)
        check(len(table) == len(self.entries) * 4)
        for at in (102, 104, 113, 115, 968, 972, 1001, 1003, 1005):
            ref = struct.unpack_from(">H", delta, at)[0]
            check(175 <= ref <= 178)
            delta[at : at + 2] = ptr(high + ref - 174)
        return rest[:4] + w.partition(delta[:148] + table + delta[740:], tag, rest[4 + length :])


def solid(w, data, topology,owners=None):
    seed, tag, rest = w.read_partition(data)
    journal = Journal(owners)
    xt = topology.encode(seed, journal)
    if not topology.point:
        # Full circular trims have no endpoint vertices.
        xt = bytearray(xt)
        xt[644:646] = ptr(0)
        xt[654:656] = ptr(0)
    return w.partition(xt, tag, journal.encode(w, rest))


def features(w, f, box, contours, shift_slots=0):
    # Points use two line handles each. Lines carry two zero-based point
    # indices, a one-based sketch line index and a persistent entity ID.
    check(len(f) == 11560 and f[6320:6332] == b"sgLineHandle")
    w.box_features(f, box)
    points = [p for loop in contours for p in loop]
    n = len(points)
    seg = []
    start = 0
    for loop in contours:
        seg.extend((start + i, start + (i + 1) % len(loop)) for i in range(len(loop)))
        start += len(loop)
    previous = {b: a for a, b in seg}
    point_records = bytearray()
    line_records = bytearray()
    relations = bytearray()
    for i, (a, b) in enumerate(seg):
        p, q = points[a], points[b]
        pt = f[6216:6394] if i == 0 else f[6394:6556]
        struct.pack_into("<I", pt, 8, i + 1)
        w.put(pt, 78, *p)
        struct.pack_into("<H", pt, 116 if not i else 100, i + 1)
        struct.pack_into("<H", pt, 128 if not i else 112, previous[i] + 1)
        point_records.extend(pt)
        line = f[6976:7068]
        struct.pack_into("<II", line, 4, i + 1, i + 1)
        struct.pack_into("<HH", line, 76, a, b)
        line_records.extend(line)
        vertical = abs(p[0] - q[0]) < 1e-12
        if vertical or abs(p[1] - q[1]) < 1e-12:
            row = f[7400:7455] if vertical else f[7455:7510]
            struct.pack_into("<H", row, 45, i + 1)
            relations.extend(row)
    count = len(relations) // 55
    chains = bytearray()
    start = 1
    for i, loop in enumerate(contours):
        chains.extend(f[7848:7869] if i == 0 else struct.pack("<H", 0x8000 + 179 + 1 + 2 * n + count + shift_slots))
        chains.extend(struct.pack("<H", len(loop)))
        for idx in range(start, start + len(loop)):
            chains.extend(struct.pack("<I", idx))
        start += len(loop)
        row = f[7887:7950]
        struct.pack_into("<I", row, 0, i + 1)
        struct.pack_into("<II", row, 22, n + 1, n + 1)
        chains.extend(row)
    # The two contour lists in the body chooser traverse opposite directions.
    # Reindex only the declared CArchive references, never ordinary coordinates.
    delta = 2 * (n - 4) + count - 4 + len(contours) - 1

    def shift(at, amount):
        struct.pack_into("<H", f, at, word(f, at) + amount)

    for at in (8718, 8864, 8866, 8962, 9002, 9006, 9008, 9228, 9232, 9304):
        shift(at, delta)
    shift(9380, delta + 4 * (n - 4))
    # The feature itself and its FR object have ordinary short references.
    for at in (8866, 9008, 9210, 9218, 9436):
        shift(at, delta)

    def handle(i):
        row = f[8880:8900]
        for j in (0, 4, 6):
            struct.pack_into("<H", row, j, word(row, j) + delta)
        struct.pack_into("<I", row, 16, i)
        return row

    struct.pack_into("<I", f, 8876, n)
    for at in (7654, 7658, 7662):
        struct.pack_into("<I", f, at, n + 1)
    struct.pack_into("<II", f, 7840, len(contours), len(contours))
    return bytearray().join(
        [
            f[:6214],
            struct.pack("<H", n),
            point_records,
            f[6880:6882],
            struct.pack("<H", n + 1),
            f[6884:6976],
            line_records,
            f[7344:7398],
            struct.pack("<H", count),
            relations,
            f[7620:7848],
            chains,
            f[7950:8880],
            b"".join(handle(i) for i in range(1, n)),
            f[8940:9026],
            b"".join(handle(i) for i in range(n, 0, -1)),
            f[9106:],
        ]
    )


def display(w, d, topology, box,owners=None):
    ts = list(w.iter_tables(d))
    check(len(ts) == 6 and len(d) == 12758)
    nf = len(topology.faces)
    # Edge pointers in the viewport use persistent Parasolid node IDs.
    edge = 200 + 2 * nf + len(topology.loops) + len(topology.fins)
    by_face = [[] for _ in range(nf)]
    for i, (loop, _, _, _) in enumerate(topology.fins):
        j = topology.loops[loop][0]
        by_face[j].append(1000 + edge + topology.edge[i])
    result = d[:5528]
    struct.pack_into("<H", result, 5500, nf)
    for i, (normal, _, tris) in enumerate(topology.faces):
        cap = i >= nf - 2
        t = ts[4 + i - (nf - 2) if cap else 0]
        if i:
            result += b"\x37\x80"
        pts = body.append_triangles(result, d[t.start - 32 : t.start], topology.vertices, normal, tris)
        tail = d[t.end : t.end + (656 if cap else 660)]
        w.put(tail, 12, *w.bounds([min(row) for row in zip(*pts)], [max(row) for row in zip(*pts)]))
        first = tail.index(b"\xff\xfe\xff", 300)
        after = first + 4 + 2 * tail[first + 3]
        second = tail.index(b"\xff\xfe\xff", after)
        tail[second - 8 : second - 4] = face_id(i, nf)[::-1]
        if owners or not cap:
            title = owners[i].label if owners else f"moFromSktEntSurfIdRep_c,24,{i + 1}, \n"
            label = title.encode("utf-16le")
            stop = second + 4 + 2*tail[second+3]
            tail[second + 3 : stop] = bytes([len(label) // 2]) + label
            tail[first + 3 : after] = bytes([len(label) // 2]) + label
            after = first + 4 + len(label)
        edges = by_face[i]
        # Point payloads are little-endian XYZ triples with a leading ID.
        records = bytearray()
        for e in edges:
            a = topology.edges[e - edge - 1000][1]
            if a<0:
                center,axis,radius=topology.circles[a]
                sample=tuple(t+v*radius for t,v in zip(center,body.perpendicular(axis)))
            else:
                sample=topology.vertices[a]
            records.extend(struct.pack("<I3d", e, *sample))
        struct.pack_into("<I", tail, after + 2, len(edges))
        tail[after + 10 : after + 122] = records
        tail[296:332] = struct.pack("<I", len(edges)) + b"".join(struct.pack("<II", j, 47951) for j in edges)
        result += tail
    for at, (a, b) in zip((12153, 12399, 12649), ((0, 1), (0, 2), (2, 1))):
        w.put(
            d,
            at,
            *(
                v
                for j in (a, b)
                for v in (0.55 * (box[j + 3] - box[j + 6]), -0.55 * (box[j + 3] - box[j + 6]))
            ),
        )
    return result + d[11110:]


def write(w, folder, item, filename):
    doc, s = w.sample(folder, "box")
    offset = item["offset"]
    low, high = [[x / 1000 - t for x, t in zip(item[k], offset)] for k in ("low", "high")]
    box = w.bounds(low, high)
    w.model_bounds(s, box)
    w.ref_planes(s, "box", box)
    topology = body.Topology(*item["mesh"])
    s[w.FEATURES] = features(w, s[w.FEATURES], box, item["contours"])
    s[w.BODY] = solid(w, s[w.BODY], topology)
    s[w.DISPLAY] = display(w, s[w.DISPLAY], topology, box)
    w.part_name(s, filename)
    d = bytes(s[w.DISPLAY])
    tables = list(w.iter_tables(d))
    check(len(tables) == len(topology.faces))
    mesh = w.mesh_from_tables(d, tables)
    w.thumbnail(s, [(mesh, (0.0, 0.0, 0.0))])
    data = storage.pack(doc, s)
    back = w.read_document_bytes(data).streams()
    check(back == s)
    f = back[w.FEATURES]
    start = f.index(b"sgLineHandle") - 106
    check(word(f, start) == len(topology.faces) - 2)
    area = 0.0
    next_point = 0
    for contour in item["contours"]:
        readback = []
        for point in contour:
            at = start + (80 if next_point == 0 else 258 + (next_point - 1) * 162)
            saved = w.doubles(f, at, 2)
            check(math.dist(saved, point) < 1e-10)
            readback.append(saved)
            next_point += 1
        area += math.fsum(x * v - y * u for (x, y), (u, v) in body.pairs(readback)) / 2
    depth_at = f.index("D1".encode("utf-16le"), f.index(b"moEndSpec_c")) + 26
    depth = w.doubles(f, depth_at, 1)[0]
    w.require(math.isclose(depth * area * 1e9, item["volume"], rel_tol=1.0e-8), "草图面积与拉伸体积不符。")
    view = w.read_saved_mesh(w.read_blocks(data))
    w.verify_mesh(view, box, "polyhedron", 0)
    return data, box, offset, view, d
