"""Write a single closed, orientable polyhedron as a 2025 Imported1 body.

The modeller input is in millimetres. A fin ends at its owning vertex. A pair
of opposite fins shares a line edge. Coplanar triangles are joined before any
topology is written. The drawing triangles are generated separately.
"""

import base64
import collections
import math
import struct
import zlib

from SWArchive2025 import check, pack, uint

LOCAL = "Config-0-FeatureBodies/LocalBodies"
NULL_REAL = -3.14158e13


def sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def unit(a):
    size = math.hypot(*a)
    if size < 1.0e-20:
        raise ValueError("出现退化的边或面，未保存。")
    return tuple(t / size for t in a)


def pairs(loop):
    for i, current in enumerate(loop):
        yield loop[i - 1], current


def planar_faces(vertices, triangles):
    adjacent = {}
    normals = []
    neighbors = collections.defaultdict(list)
    for face, tri in enumerate(triangles):
        a, b, c = (vertices[i] for i in tri)
        normals.append(unit(cross(sub(b, a), sub(c, a))))
        for x, y in pairs(tri):
            if (x, y) in adjacent:
                raise ValueError("存在重叠或方向不一致的面。")
            adjacent[x, y] = face
    for (a, b), f in adjacent.items():
        other = adjacent.get((b, a))
        if other is None:
            raise ValueError("未能闭合实体边界。")
        neighbors[f].append(other)
    available = set(range(len(triangles)))
    faces = []
    for start, normal in enumerate(normals):
        if start not in available:
            continue
        available.remove(start)
        todo = [start]
        members = []
        border = set()
        origin = vertices[triangles[start][0]]
        while todo:
            f = todo.pop()
            members.append(triangles[f])
            for a, b in pairs(triangles[f]):
                if (b, a) in border:
                    border.remove((b, a))
                else:
                    border.add((a, b))
            for other in neighbors[f]:
                if other not in available or math.dist(normals[other], normal) > 2.0e-9:
                    continue
                if any(abs(dot(normal, sub(vertices[v], origin))) > 1.0e-10 for v in triangles[other]):
                    continue
                available.remove(other)
                todo.append(other)
        boundary = dict(border)
        if len(boundary) != len(border):
            raise ValueError("平面边界在单一点自交。")
        loops = []
        while boundary:
            first = min(boundary)
            loop = [first]
            while True:
                end = boundary.pop(loop[-1], None)
                check(end is not None)
                if end == first:
                    break
                loop.append(end)
            check(len(loop) >= 3)
            area = sum(
                dot(cross(sub(vertices[a], origin), sub(vertices[b], origin)), normal) for a, b in pairs(loop)
            )
            loops.append((area, loop))
        loops.sort(reverse=True)
        check(loops and loops[0][0] > 0 and all(a < 0 for a, l in loops[1:]))
        faces.append((normal, [l for a, l in loops], members))
    return faces


def perpendicular(axis):
    return unit(cross(axis, (0.0, 0.0, 1.0) if abs(axis[2]) < 0.8 else (1.0, 0.0, 0.0)))


def analytic_walls(item, offset, vertices, faces):
    """Replace full cylindrical strips by exact OCCT radii, not fitted circles."""
    circles = {}
    walls = []
    used = set()
    correction = 0.0
    for cylinder in item.get("cylinders", []):
        ends = [sub(tuple(v / 1000 for v in cylinder[k]), offset) for k in ("start", "end")]
        radius = cylinder["radius"] / 1000
        axis = unit(sub(ends[1], ends[0]))
        rims = []
        for center in ends:
            hits = set()
            for i, p in enumerate(vertices):
                vec = sub(p, center)
                if abs(dot(axis, vec)) < 1.0e-9 and abs(math.hypot(*vec) - radius) < 1.0e-9:
                    hits.add(i)
            rims.append(hits)
        members = []
        if min(map(len, rims)) < 3:
            raise ValueError("未找到圆柱的两条闭合圆边。")
        # Every triangle of a complete side wall has points on both rims.
        all_ids = rims[0] | rims[1]
        for i, (_, loops, tris) in enumerate(faces):
            if i in used:
                continue
            if all(
                all(k in all_ids for k in tri)
                and any(k in rims[0] for k in tri)
                and any(k in rims[1] for k in tri)
                for tri in tris
            ):
                members.append(i)
        if not members:
            raise ValueError("圆柱壁与边界不匹配。")
        used.update(members)
        normal = faces[members[0]][0]
        radial = sub(vertices[faces[members[0]][2][0][0]], ends[0])
        outer = dot(normal, radial) > 0
        side_loops = []
        areas = []
        for ring, center in zip(rims, ends):
            match = []
            for i, (_, loops, _) in enumerate(faces):
                if i in used:
                    continue
                for j, loop in enumerate(loops):
                    if len(loop) == len(ring) and set(loop) == ring:
                        match.append((i, j, loop))
            if len(match) != 1:
                raise ValueError("圆边与相邻平面的拓扑不匹配。")
            index, j, loop = match[0]
            signed = (
                sum(
                    dot(axis, cross(sub(vertices[a], center), sub(vertices[b], center)))
                    for a, b in pairs(loop)
                )
                / 2
            )
            areas.append(abs(signed))
            direction = axis if signed > 0 else tuple(-a for a in axis)
            tag = -1 - len(circles)
            circles[tag] = (center, direction, radius)
            faces[index][1][j] = [tag]
            side_loops.append([tag])
        check(abs(areas[0] - areas[1]) < 1.0e-10)
        correction += (1 if outer else -1) * (math.pi * radius**2 - areas[0]) * math.dist(*ends)
        triangles = [tri for i in members for tri in faces[i][2]]
        walls.append(((ends[0], axis, radius, outer), side_loops, triangles))
    if used:
        faces[:] = [f for i, f in enumerate(faces) if i not in used] + walls
    return circles, correction


def geometry(item, assembly):
    raw = base64.b64decode(item["triangles"], validate=True)
    check(raw and len(raw) % 72 == 0)
    low, high = item["low"], item["high"]
    offset = tuple((a + b) / 2000 if assembly else 0.0 for a, b in zip(low, high))
    vertices = []
    triangles = []
    ids = {}
    for row in struct.iter_unpack("<9d", raw):
        tri = []
        for i in (0, 3, 6):
            p = tuple(row[i + k] / 1000 - offset[k] for k in range(3))
            check(all(math.isfinite(x) and abs(x) < 100 for x in p))
            key = tuple(round(x, 11) for x in p)
            if key not in ids:
                ids[key] = len(vertices)
                vertices.append(p)
            tri.append(ids[key])
        if len(set(tri)) == 3:
            triangles.append(tuple(tri))
    check(len(triangles) >= 4)
    faces = planar_faces(vertices, triangles)
    if item.get("rounds"):
        from SWRolling2025 import trims
        faces, circles, extra = trims(item, offset, vertices, faces)
    else:
        circles, extra = analytic_walls(item, offset, vertices, faces)
    if len(faces) >= 32767:
        raise ValueError("导入实体的平面数量超出短记录容量，请简化曲面。")
    ref = vertices[0]
    volume = (
        math.fsum(
            dot(sub(vertices[a], ref), cross(sub(vertices[b], ref), sub(vertices[c], ref)))
            for a, b, c in triangles
        )
        / 6
    )
    volume += extra
    relative = abs(volume * 1.0e9 / item["volume"] - 1)
    if volume <= 0 or relative > (0.005 if item.get("faceted") else 1.0e-7):
        raise ValueError("分面体积与实体偏差过大，未保存。")
    return vertices, faces, offset, circles


def ptr(val):
    if 0 <= val < 32767:
        return struct.pack(">h", val + 1)
    check(32767 <= val < 32767 * 32768)
    quotient, remainder = divmod(val, 32767)
    return struct.pack(">hh", -remainder - 1, quotient)


def refs(*values):
    return b"".join(ptr(i) for i in values)


def integer(x):
    return struct.pack(">i", x)


def vec(p):
    return struct.pack(">3d", *p)


class Topology:
    """One solid region, one outer shell and its reverse (void) side."""

    def __init__(self, vertices, faces, circles=None):
        self.circles = circles or {}
        self.vertices = vertices
        self.faces = faces
        self.fins = []
        self.loops = []
        self.edges = []
        self.incoming = collections.defaultdict(list)
        self.first = []
        self.other = {}
        self.edge = {}
        self.point = {}
        directed = {}
        for f, (_, loops, _) in enumerate(faces):
            self.first.append(len(self.loops))
            for j, loop in enumerate(loops):
                start = len(self.fins)
                k = len(self.loops)
                self.loops.append((f, start, j + 1 < len(loops)))
                for l, (a, b) in enumerate(pairs(loop)):
                    if b < 0:
                        check(b in self.circles and len(loop) == 1)
                        fin = len(self.fins)
                        self.fins.append((k, fin, fin, b))
                        if b in directed:
                            other = directed.pop(b)
                            self.other[other] = fin
                            self.other[fin] = other
                            self.edge[fin] = self.edge[other] = len(self.edges)
                            self.edges.append((other, b, b))
                        else:
                            directed[b] = fin
                        continue
                    check((a, b) not in directed)
                    fin = len(self.fins)
                    directed[a, b] = fin
                    self.incoming[b].append(fin)
                    if b not in self.point:
                        self.point[b] = len(self.point)
                    self.fins.append((k, start + (l + 1) % len(loop), start + (l - 1) % len(loop), b))
                    if (b, a) in directed:
                        opposite = directed[b, a]
                        self.other[opposite] = fin
                        self.other[fin] = opposite
                        self.edge[fin] = self.edge[opposite] = len(self.edges)
                        self.edges.append((opposite, b, a))
        check(len(self.fins) == 2 * len(self.edges))
        # Reject separate shells and vertex-only contacts.
        seen = {0}
        pending = [0]
        while pending:
            f = pending.pop()
            for g in (self.other[f], self.fins[f][1]):
                if g not in seen:
                    seen.add(g)
                    pending.append(g)
        # A face can also connect its outer wire to one or more holes.
        if len(seen) != len(self.fins):
            linked = collections.defaultdict(set)
            for f, g in self.other.items():
                linked[self.loops[self.fins[f][0]][0]].add(self.loops[self.fins[g][0]][0])
            seen = {0}
            pending = [0]
            while pending:
                for f in linked[pending.pop()]:
                    if f not in seen:
                        seen.add(f)
                        pending.append(f)
            if len(seen) != len(faces):
                raise ValueError("导入实体暂不支持分离的壳或封闭内腔。")
        self.next_at = {}
        for vertex, fins in self.incoming.items():
            ring = set()
            p = fins[0]
            while p not in ring:
                ring.add(p)
                p = self.other[self.fins[p][1]]
            check(p == fins[0] and len(ring) == len(fins))
            self.next_at.update(zip(fins, fins[1:] + [None]))

    def encode(self, seed, profile=None):
        # The seed supplies the modeller's schema descriptors and Imported1
        # body metadata. None of its surfaces, edges or vertices are retained.
        check(profile or (len(seed) == 5386 and seed[90:92] == b"\x00\x0c"))
        nf, nl, ne, nv = len(self.faces), len(self.loops), len(self.edges), len(self.point)
        face = 200 if profile else 161
        plane = face + nf
        loop = plane + nf
        fin = loop + nl
        edge = fin + len(self.fins)
        line = edge + ne
        vertex = line + ne
        point = vertex + nv
        attr = point + nv
        field = attr + nf
        high = field + 2 * nf + 1000
        if profile:
            out = profile.prefix(seed, plane, line, point, edge, vertex, attr, nf)
            owner, void, solid, front = 2, 10, 40, 45
            region_schema = seed[1930:1961]
        else:
            owner, void, solid, front = 1, 9, 16, 21
            region_schema = seed[831:862]
            out = bytearray(seed[:604])
            struct.pack_into(">i", out, 374, high)
            out[414:418] = refs(0, 0)
            out[427:433] = refs(plane, line, point if nv else 0)
            out[437:443] = refs(9, edge, vertex if nv else 0)
            out[588:592] = integer(12)
            # Retain the body's attribute chain and add one face-ID chain.
            out.extend(seed[4059:4096] + integer(12) + integer(0) + ptr(0))
            out.extend(refs(attr + nf - 1, *range(112, 121), 12, 2, *([0] * 8)))
            out.extend(seed[4146:4422])
            out.extend(seed[2837:2868] + seed[3214:3220] + ptr(0) + seed[3222:3259])
            out.extend(seed[3303:3324])
            attr_start = (4422, 4491, 4582, 4683, 4786, 4878, 4973, 5058, 5147, 5224, 5308)
            meta = bytearray(seed[4422:5382])
            for pos in attr_start:
                meta[pos - 4422 + 8 : pos - 4422 + 10] = ptr(0)
            # The first occurrence of a variable-size node has a schema token.
            for pos in (4923, 4535):
                meta[pos - 4422 + 2 : pos - 4422 + 2] = b"\xff"
            out.extend(meta)
        virgin = {13, 14, 15, 16, 17, 18, 19, 29, 30, 31, 50, 51}

        def node(kind, index, data):
            if profile:
                profile.node(kind, index)
            out.extend(struct.pack(">H", kind))
            if kind in virgin:
                virgin.remove(kind)
                out.extend(region_schema if kind == 19 else b"\xff")
            out.extend(ptr(index) + data)

        def chain(base, i, n):
            return base + i - 1 if i else 0, base + i + 1 if i + 1 < n else 0

        def nid(i):
            return integer(1000 + i)

        node(13, 6, nid(6) + refs(0, owner, 0, face, 0, 0, solid, 0))
        node(13, front, nid(front) + refs(0, 0, 0, 0, 0, 0, void, face))
        node(19, void, nid(void) + refs(0, owner, solid, 0, front, 0) + b"V" + ptr(0))
        node(19, solid, nid(solid) + refs(0, owner, 0, void, 6, 0) + b"S" + ptr(0))
        unknown = struct.pack(">d", NULL_REAL)
        for i, (normal, loops, _) in enumerate(self.faces):
            prev, nxt = chain(face, i, nf)
            curved = len(normal) == 4
            sense = b"-" if curved and not normal[3] else b"+"
            node(
                14,
                face + i,
                (profile.face_id(i, nf) if profile else nid(face + i))
                + ptr(attr + i)
                + unknown
                + refs(nxt, prev, loop + self.first[i], 6, plane + i)
                + sense
                + refs(0, 0, nxt, prev, front),
            )
            prev, nxt = chain(plane, i, nf)
            surface = nid(plane + i) + refs(0, face + i, nxt, prev, 0) + b"+"
            if curved:
                center, axis, radius, outer = normal
                node(
                    51,
                    plane + i,
                    surface + vec(center) + vec(axis) + struct.pack(">d", radius) + vec(perpendicular(axis)),
                )
            else:
                x = loops[0][0]
                origin = self.vertices[x] if x >= 0 else self.circles[x][0]
                node(50, plane + i, surface + vec(origin) + vec(normal) + vec(perpendicular(normal)))
            if profile:
                profile.attributes(out, seed, attr, face, nf, i)
                continue
            # The FACE_ID_2001 values identify the imported feature and
            # the face within it. Use the same order in the display lists.
            prev, nxt = chain(attr, i, nf)
            out.extend(
                b"\x00\x51"
                + integer(4)
                + ptr(attr + i)
                + nid(attr + i)
                + refs(87, face + i, 0, 0, prev, nxt, 0, 0, field + 2 * i, field + 2 * i + 1)
            )
            out.extend(b"\x00\x52" + integer(5) + ptr(field + 2 * i) + seed[3267:3283] + integer(i))
            out.extend(b"\x00\x52" + integer(2) + ptr(field + 2 * i + 1) + nid(face + i) + integer(1))
        for i, (face_index, start, more) in enumerate(self.loops):
            node(
                15,
                loop + i,
                nid(loop + i) + refs(0, fin + start, face + face_index, loop + i + 1 if more else 0),
            )
        for i, (loop_index, nxt, prev, end) in enumerate(self.fins):
            other = self.other[i]
            at = self.next_at.get(i)
            node(
                17,
                fin + i,
                refs(
                    0,
                    loop + loop_index,
                    fin + nxt,
                    fin + prev,
                    vertex + self.point[end] if end >= 0 else 0,
                    fin + other,
                    edge + self.edge[i],
                    0,
                    fin + at if at is not None else 0,
                )
                + (b"+" if i < other else b"-"),
            )
        for i, (start, a, b) in enumerate(self.edges):
            prev, nxt = chain(edge, i, ne)
            node(
                16,
                edge + i,
                nid(edge + i) + ptr(0) + unknown + refs(fin + start, prev, nxt, line + i, 0, 0, owner),
            )
            prev, nxt = chain(line, i, ne)
            geom = nid(line + i) + refs(0, edge + i, nxt, prev, 0) + b"+"
            trimmed = self.circles.get(tuple(sorted((a, b))))
            if a < 0 or trimmed:
                if trimmed:
                    center, radius = trimmed
                    axis = unit(cross(sub(self.vertices[a],center), sub(self.vertices[b],center)))
                else:
                    center, axis, radius = self.circles[a]
                node(
                    31,
                    line + i,
                    geom + vec(center) + vec(axis) + vec(perpendicular(axis)) + struct.pack(">d", radius),
                )
            else:
                u, v = self.vertices[a], self.vertices[b]
                node(30, line + i, geom + vec(u) + vec(unit(sub(v, u))))
        for k, i in self.point.items():
            prev, nxt = chain(vertex, i, nv)
            node(
                18,
                vertex + i,
                nid(vertex + i)
                + refs(0, fin + self.incoming[k][0], prev, nxt, point + i)
                + unknown
                + ptr(owner),
            )
            prev, nxt = chain(point, i, nv)
            node(29, point + i, nid(point + i) + refs(0, vertex + i, nxt, prev) + vec(self.vertices[k]))
        return bytes(out) + struct.pack(">HH", 1, 1)


def descriptor(size, count, payload):
    check(len(payload) == size * count)
    return struct.pack("<4I", size, 100 if size == 12 else 8, 2, count) + payload


def append_triangles(out, head, vertices, normal, tris):
    n = len(tris)
    pts = [vertices[k] for tri in tris for k in tri]
    out.extend(struct.pack("<II", n, n) + head)
    out.extend(descriptor(4, n, struct.pack("<I", 3) * n))
    out.extend(descriptor(12, 3 * n, b"".join(struct.pack("<3f", *p) for p in pts)))
    if len(normal) == 4:
        center, axis, radius, outer = normal
        normals = []
        for p in pts:
            delta = sub(p, center)
            along = dot(delta, axis)
            normals.append(
                tuple((a - along * b) / (radius if outer else -radius) for a, b in zip(delta, axis))
            )
        raw = b"".join(struct.pack("<3f", *v) for v in normals)
    else:
        raw = struct.pack("<3f", *normal) * (3 * n)
    out.extend(descriptor(12, 3 * n, raw))
    out.extend(descriptor(4, 4 * n, struct.pack("<4I", 1, 0, 0, 0) * n))
    out.extend(descriptor(4, n, struct.pack("<I", 4) * n))
    out.extend(descriptor(1, 4 * n, bytes(4 * n)))
    return pts


def display(w, d, vertices, faces):
    # Indexed display strips are separate from the exact model. A planar
    # region may have internal holes and arbitrarily many triangles.
    check(d.index(b"uoTempFaceTessData_c") == 4568)
    tail = d[7256 : 7256 + 568]
    out = bytearray(d[:4560]) + struct.pack("<H", len(faces)) + d[4562:4588]
    for i, (normal, loops, tris) in enumerate(faces):
        if i:
            out.extend(b"\x36\x80")
        pts = append_triangles(out, d[4596:4628], vertices, normal, tris)
        face = bytearray(tail)
        lo = [min(a) for a in zip(*pts)]
        hi = [max(a) for a in zip(*pts)]
        w.put(face, 12, *w.bounds(lo, hi))
        struct.pack_into("<I", face, 496, 1161 + i)
        # The seed uses two circular edge IDs. An empty edge overlay
        # leaves all selection geometry to the B-rep.
        check(uint(face, 394) == 2)
        face[394:458] = bytes(8)
        title = f"moSimpleSurfIdRep_c,9,{i}, \n"
        record = b"\xff\xfe\xff" + bytes([len(title)]) + title.encode("utf-16le")
        marker = tail[336:392]
        check(tail[504:560] == marker)
        face = face.replace(marker, record)
        out.extend(face)
    out.extend(d[27516 + 568 :])
    return out


def section(seed, body):
    # The outer feature record includes a one-byte flag before the section.
    check(uint(seed, 39) == len(seed) - 43 and uint(seed, 44) == len(seed) - 48)
    chunks = []
    for start in range(0, len(body), 1048576):
        part = body[start : start + 1048576]
        raw = zlib.compress(part, 9)
        chunks.append(struct.pack("<II", len(part), len(raw)) + raw)
    data = seed[48:64] + b"".join(chunks) + bytes(8)
    return seed[:39] + struct.pack("<IBI", len(data) + 5, 0, len(data)) + data


def unpack(data):
    check(uint(data, 39) == len(data) - 43 and uint(data, 44) == len(data) - 48)
    pos = 64
    segments = []
    while pos < len(data) - 8:
        size = uint(data, pos)
        compressed = uint(data, pos + 4)
        raw = zlib.decompress(data[pos + 8 : pos + 8 + compressed])
        check(len(raw) == size)
        pos += 8 + compressed
        segments.append(raw)
    check(pos == len(data) - 8 and not any(data[pos:]))
    return b"".join(segments)


def imported(w, folder, item, assembly, filename):
    doc, s = w.sample(folder, "polyhedron")
    vertices, faces, offset, circles = geometry(item, assembly)
    top = Topology(vertices, faces, circles)
    body = top.encode(unpack(s[LOCAL]))
    s[LOCAL] = section(s[LOCAL], body)
    lo = [min(a) for a in zip(*vertices)]
    hi = [max(a) for a in zip(*vertices)]
    box = w.bounds(lo, hi)
    w.model_bounds(s, box)
    s[w.DISPLAY] = display(w, s[w.DISPLAY], vertices, faces)
    w.part_name(s, filename)
    d = bytes(s[w.DISPLAY])
    tables = list(w.iter_tables(d))
    check(len(tables) == len(faces))
    mesh = w.mesh_from_tables(d, tables)
    w.thumbnail(s, [(mesh, (0.0, 0.0, 0.0))])
    data = pack(doc, s)
    back = w.read_document_bytes(data).streams()
    check(back == s and unpack(back[LOCAL]) == body)
    view = w.read_saved_mesh(w.read_blocks(data))
    check(view and len(view.triangles) == sum(len(row[2]) for row in faces))
    w.verify_mesh(view, box, "polyhedron", 0)
    return data, box, offset, view, d
