"""Trim finite circular edges from kernel edge centres, without fitting display facets."""

import math

import SWBody2025 as body
from SWDesign2025 import check, text, unique
from SWProgram2025 import Owner, face_owners, number, put16, put32, short, tag


def trims(item, offset, vertices, faces):
    check(not item.get("cylinders"), "圆角与整圆柱面组合的拓扑尚未支持。")
    occupied = set()
    arcs = {}
    walls = []
    correction = 0.0
    for spec in item["rounds"]:
        ends = sorted(
            [body.sub(tuple(x * 0.001 for x in spec[k]), offset) for k in ("start", "end")],
            key=lambda p: p[2],
        )
        low, high = ends
        radius = spec["radius"] * 0.001
        height = high[2] - low[2]
        check(radius > 1e-8 and height > 1e-8 and math.dist(low[:2], high[:2]) < 1e-9)
        rims = [
            {
                i
                for i, p in enumerate(vertices)
                if abs(p[2] - end[2]) < 1e-8 and abs(math.dist(p[:2], end[:2]) - radius) < 1e-8
            }
            for end in ends
        ]
        combined = rims[0] | rims[1]
        members = []
        for i, (_, _, tris) in enumerate(faces):
            if i in occupied:
                continue
            if all(all(v in combined for v in t) and all(set(t) & ring for ring in rims) for t in tris):
                members.append(i)
        check(members, "圆角的两条边界与实体不一致。")
        occupied.update(members)
        triangles = [t for i in members for t in faces[i][2]]
        outer = body.dot(faces[members[0]][0], body.sub(vertices[triangles[0][0]], low)) > 0
        directed = set()
        for tri in triangles:
            for a, b in body.pairs(tri):
                if (b, a) in directed:
                    directed.remove((b, a))
                else:
                    directed.add((a, b))
        following = dict(directed)
        check(len(following) == len(directed))
        # A finite cylindrical strip has two straight generators. Keep the
        # endpoint vertices, replacing each intervening chain by one arc.
        keep = {v for a, b in directed if (a in rims[0]) != (b in rims[0]) for v in (a, b)}
        check(len(keep) == 4)
        loop = []
        start = min(keep)
        v = start
        for _ in range(len(directed)):
            if v in keep:
                loop.append(v)
            v = following[v]
        check(v == start and len(loop) == 4 and len(set(loop)) == 4)
        for i, (ring, c) in enumerate(zip(rims, ends)):
            endpoints = keep & ring
            check(len(endpoints) == 2)
            a, b = sorted(endpoints)
            arcs[(a, b)] = (c, radius)
            remove = ring - endpoints
            check(remove)
            hits = 0
            for j, (normal, loops, _) in enumerate(faces):
                if j in occupied:
                    continue
                for k, indices in enumerate(loops):
                    if not (remove & set(indices)):
                        continue
                    check(abs(normal[2]) > 0.99999999 and ring <= set(indices))
                    simple = [v for v in indices if v not in remove]
                    check(any({u, v} == endpoints for u, v in body.pairs(simple)))
                    loops[k] = simple
                    hits += 1
            check(hits == 1)
            if i == 0:
                for u, v in directed:
                    if u not in ring or v not in ring:
                        continue
                    chord = math.dist(vertices[u], vertices[v])
                    angle = 2 * math.asin(min(1.0, chord / (2 * radius)))
                    correction += (1 if outer else -1) * height * radius**2 * (angle - math.sin(angle)) / 2
        walls.append(((low, (0.0, 0.0, 1.0), radius, outer), [loop], triangles))
    return [face for i, face in enumerate(faces) if i not in occupied] + walls, arcs, correction


class Fillet:
    feature = 66

    def __init__(self, op, seed):
        p = op["parameters"]
        check(
            not any(p.get(k) for k in ("variable", "multipleRadius", "blendStyle")), "需要恒定半径边线圆角。"
        )
        self.radius = p.get("r", 1) * 0.001
        self.title = unique(op["name"], {seed["name"].casefold()})
        self.edges = []

    def xml(self, root):
        from xml.etree import ElementTree as ET

        node = ET.SubElement(root, "Feature", id=str(self.feature), Name=self.title, Type="Fillet")
        ET.SubElement(node, "Dimension", Name="D1").text = format(self.radius * 1000, ".12g")

    def owners(self, program, topology):
        from types import SimpleNamespace

        from SWOperations2025 import stamp

        # Match each surviving cylindrical wall to its two generating
        # straight faces, preserving the sketch entity IDs rather than
        # relying on OCCT's iteration order.
        faces = topology.faces
        flat = [i for i, f in enumerate(faces) if len(f[0]) == 3]
        base = face_owners(
            program, SimpleNamespace(vertices=topology.vertices, faces=[faces[i] for i in flat])
        )
        owners = dict(zip(flat, base))
        for i, (surface, loops, _) in enumerate(faces):
            if i in owners:
                continue
            _, _, r, outer = surface
            check(outer and abs(r - self.radius) < 1e-8, "圆角曲面方向或半径不符。")
            adjacent = []
            boundary = set(loops[0])
            for j in flat:
                key = owners[j].key
                if key[0] == 74 and len(set(faces[j][1][0]) & boundary) >= 2:
                    adjacent.append(key[4])
            check(len(adjacent) == 2, "圆角需要两条唯一的相邻直线。")
            self.edges.append(tuple(adjacent))
            n = len(self.edges)
            owners[i] = Owner(
                (72, self.feature, stamp(1), 0, n), f"moFilletSurfIdRep_c,{self.feature},{n}, \n"
            )
        check(0 < len(self.edges) < 512 and len(set(self.edges)) == len(self.edges))
        return [owners[i] for i in range(len(faces))]

    def encode(self, w, folder, seed_slot, cursor, change, inc, shift):
        from SWOperations2025 import declare, layout, stamp

        r = layout(w, folder, "fillet")[14246:19299]
        check(r.startswith(declare("Fillet_c")) and r[710:728] == declare("moCompEdge_c"))
        n = len(self.edges)
        fid = self.feature
        own = cursor + 1
        surface = own + 6
        edge = surface + 2 * n
        comp = edge + 2 + 9 * n
        faceclass = comp + 26 + 2 * n
        put32(r, 42, fid)
        put32(r, 74, 571)
        put16(r, 195, 58)
        put32(r, 197, 102)
        put32(r, 273, n)
        put32(r, 307, n + 1)
        put16(r, 410, n)
        put16(r, 708, n)
        put32(r, 1821, fid - 1)
        put32(r, 3233, n)
        put32(r, 4387, n)
        for pos in (1810, 2090, 2324, 2348, 2820, 4399, 4709):
            w.put(r, pos, self.radius)
        for pos in (239, 706, 1030, 1034, 1038, 1054, 3171):
            r[pos : pos + 2] = tag((99 if pos == 239 else 95) + shift)
        r[1640:1642] = tag(240 + inc + shift)
        r[1776:1778] = tag(244 + inc + shift)
        r[2360:2362] = tag(247 + inc + shift)

        def reference(pos, slot):
            r[pos : pos + 2] = tag(slot + shift + change)

        for at in (335, 374, 394):
            put16(r, at - 2, own)
            reference(at, 206)
            put16(r, at + 2, 209 + change + shift)
            put32(r, at + 4, fid)
            put32(r, at + 8, stamp(1))
        for at in (460, 604, 3008, 3649, 4203, 4543, 4853):
            for diff in (0, 20, 40, 64):
                pos = at + diff
                reference(pos - 8, 213 if diff < 40 else 204)
                reference(pos - 4, 206)
                put16(r, pos - 2, 209 + shift + change)
                put32(r, pos, 24)
                put32(r, pos + 4, stamp(0))
        for pos in (878, 2872, 3513, 4067, 4407, 4717):
            r[pos : pos + 2] = tag(comp)
        for pos in (2960, 3601, 4155, 4495, 4805):
            r[pos : pos + 2] = tag(edge)
        for pos in (3341, 3895):
            reference(pos, 202)
        for pos in (3381, 3935):
            r[pos : pos + 2] = tag(surface)
            for delta in (0, 20, 40, 64):
                off = pos + delta
                reference(off + 4, 206)
                put16(r, off + 6, 209 + shift + change)
                put32(r, off + 8, 24 if delta else fid)
                put32(r, off + 12, stamp(int(not delta)))

        def patch_edges(buf, base, pair):
            for j, idx in enumerate(pair):
                put32(buf, base + 20 * j, idx)
            return buf

        out = r[:16] + text(self.title) + r[34:347]
        for j in range(n):
            out += declare("moFilletSurfIdRep_c") if not j else tag(surface)
            out += r[372:386] + number(j + 1)
        out += short(n)
        for i, pair in enumerate(self.edges):
            out += declare("moEdgeRef_c") if not i else tag(edge)
            out += patch_edges(r[414:556], 54, pair)
        out += r[700:710]
        for i in range(n):
            out += declare("moCompEdge_c") if not i else tag(comp)
            ent = r[880:1030]
            put16(ent, 86, edge + 1 + 9 * i)
            out += ent
        patch_edges(r, 3016, self.edges[-1])
        out += r[1030:1082] + declare("moDisplayRadialDim_c") + r[1084:3237]
        for i, pair in enumerate(self.edges):
            out += declare("moCompFace_c") if not i else tag(faceclass)
            entry = r[3809:4361]
            put32(entry, 3947 - 3809, i + 1)
            patch_edges(entry, 3657 - 3255, pair)
            put32(entry, 3433 - 3255, pair[1])
            put32(entry, 3477 - 3255, pair[0])
            out += entry
        out += r[4361:4391]
        for i, pair in enumerate(self.edges):
            entry = r[4391:4701]
            put32(entry, 4, i + 1)
            patch_edges(entry, 4551 - 4391, pair)
            out += entry
        out += r[5011:]
        return out
