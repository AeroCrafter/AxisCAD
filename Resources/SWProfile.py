"""Recognise driven rectangular through openings in a single XZ extrusion.

Use the sketch witnesses, parameter history, planar faces and typed Parasolid
records together. Offsets are local to a matched record, never a document.
"""

import itertools
import math
import re
import struct
import zlib
from dataclasses import dataclass

from sldprt.savedmesh import iter_tables

FEATURES = "Contents/Config-0-ResolvedFeatures"
BODY = "Contents/Config-0-Partition"
DISPLAY = "Contents/DisplayLists"
MARK = struct.pack("<4I", 8, 16, 1, 1)


def require(value, reason="草图、标注和实体未能一一对应，已停止修改。"):
    if not value:
        raise ValueError(reason)


def near(a, b):
    return abs(a - b) < 1.0e-9


def bounds(a):
    return min(a), max(a)


def double(b, i):
    return struct.unpack_from("<d", b, i)[0]


def equal(a, b):
    return all(near(x, y) for x, y in zip(a, b, strict=True))


def walk_numbers(b, x):
    # Narrow the search by exponent. Check the complete float64 and its neighbour.
    needle = struct.pack("<d", x)[-3:]
    for m in re.finditer(re.escape(needle), b):
        at = m.start() - 5
        if at >= 0 and near(double(b, at), x):
            yield at


def analytic(data, *, multiple=False):
    import sldprt2xt.parasolid as para
    from sldprt2xt.builtin import base_schema
    from sldprt2xt.xt.binary import parse_nodes

    span, tag, expanded, size = struct.unpack_from("<I16sII", data)
    if span > size + 32:
        from NativeGeometry import transmit

        xt = bytearray(transmit(data, 0))
    else:
        require(
            span == size + 32
            and span <= len(data)
            and data[span - 4 : span] == bytes(4)
            and 0 < expanded <= 8_000_000
        )
        inflater = zlib.decompressobj()
        xt = bytearray(inflater.decompress(data[28 : span - 4], expanded + 1))
        require(len(xt) == expanded and inflater.eof and xt.startswith(b"PS"))
    t = para.read_binary_transmit(bytes(xt))
    nodes, _ = parse_nodes(
        t.data, t.body_offset, base_schema(), current=None, header={}
    )
    count = sum(n.name == "BODY" for n in nodes)
    require(1 <= count <= (32 if multiple else 1), "实体数量超出可验证范围。")
    return xt, nodes, tag, data[span:]


def corners(b, i):
    return [struct.unpack_from("<2d", b, i - 218 + j * 24) for j in range(4)]


@dataclass
class Opening:
    # profile coordinates (x, -z) in metres, fixed rim at y[1]
    x: tuple
    y: tuple
    floor: float
    roof: float
    dims: dict
    offsets: dict

    def vertex(self, p):
        return any(equal(p, corner) for corner in itertools.product(self.x, self.y))

    def move(self, x, y, target):
        a, b = target
        return (math.copysign(a / 2, x), self.y[1] - b if near(y, self.y[0]) else y)

    def parameters(self):
        return [
            {
                "name": k,
                "mm": round(v[1] * 1000, 8),
                "role": "槽宽" if v[0] == 0 else "槽长",
            }
            for k, v in self.dims.items()
        ]

    def target(self, fields):
        require(fields and fields.keys() <= self.dims.keys())
        lengths = [hi - lo for lo, hi in [self.x, self.y]]
        for k, value in fields.items():
            require(
                type(value) in (int, float)
                and math.isfinite(value)
                and 0.01 <= value <= 500,
                "请输入 0.01 至 500 mm 的有效尺寸。",
            )
            lengths[self.dims[k][0]] = value / 1000
        return tuple(lengths)

    def sketch(self, b, target):
        out = bytearray(b)
        for axis, old, at, ann in self.dims.values():
            for j in (at, ann, ann + 24, ann + 66, ann + 82):
                if near(double(b, j), old):
                    struct.pack_into("<d", out, j, target[axis])
        # Original sketch vertices and witness point copies on adjacent dimensions.
        for i in self.offsets:
            x, y = struct.unpack_from("<2d", b, i)
            struct.pack_into("<2d", out, i, *self.move(x, y, target))
        return bytes(out)

    def body(self, raw, target):
        xt, nodes, tag, rest = analytic(raw)
        count = {"POINT": 0, "LINE": 0, "PLANE": 0}
        # The same x coordinate may also belong to a notch elsewhere. Collect
        # owning edges and planar loops via topology, never via coordinate alone.
        vertices = {
            n.values["owner"]
            for n in nodes
            if n.name == "POINT"
            and self.vertex((n.values["pvec"][0], -n.values["pvec"][2]))
        }
        require(len(vertices) == 8)
        edge_ends, loop_ends = {}, {}
        for he in nodes:
            if he.name == "HALFEDGE":
                edge_ends.setdefault(he.values["edge"], set()).add(he.values["vertex"])
                loop_ends.setdefault(he.values["loop"], set()).add(he.values["vertex"])
        edges = {k for k, v in edge_ends.items() if len(v) == 2 and v <= vertices}
        faces = {
            n.values["face"]
            for n in nodes
            if n.name == "LOOP"
            and len(loop_ends.get(n.index, ())) == 4
            and loop_ends[n.index] <= vertices
        }
        require(len(edges) == 12 and len(faces) == 6)
        owners = {"POINT": vertices, "LINE": edges, "PLANE": faces}
        for n in nodes:
            if n.name not in count or n.values["owner"] not in owners[n.name]:
                continue
            p = n.values["pvec"]
            x, h, z = p
            corner = self.vertex((x, -z))
            on_x = any(near(x, v) for v in self.x) and near(z, 0)
            on_z = any(near(-z, v) for v in self.y) and near(x, 0)
            if not (near(h, self.floor) or near(h, self.roof)):
                continue
            if n.name == "POINT":
                if not corner:
                    continue
            elif n.name == "LINE":
                direction = n.values["direction"]
                if not (
                    (corner and near(abs(direction[1]), 1))
                    or (on_x and near(abs(direction[2]), 1))
                    or (on_z and near(abs(direction[0]), 1))
                ):
                    continue
            else:
                normal = n.values["normal"]
                if not (
                    (on_x and near(abs(normal[0]), 1))
                    or (on_z and near(abs(normal[2]), 1))
                ):
                    continue
            needle = struct.pack(">3d", *p)
            at = xt.find(needle, n.start, n.end)
            require(
                at >= 0 and xt.find(needle, at + 1, n.end) < 0, "实体节点的坐标不唯一。"
            )
            nx, ny = self.move(x, -z, target)
            struct.pack_into(
                ">3d", xt, at, nx if not on_z else x, h, -ny if not on_x else z
            )
            count[n.name] += 1
        require(
            count == {"POINT": 8, "LINE": 12, "PLANE": 4},
            f"槽壁与实体拓扑不匹配。{count}",
        )
        payload = zlib.compress(xt, 9)
        return (
            struct.pack("<I16sII", 32 + len(payload), tag, len(xt), len(payload))
            + payload
            + bytes(4)
            + rest
        )

    def mesh(self, b, target):
        out = bytearray(b)
        tables = list(iter_tables(b))
        sides = skins = lines = 0
        seen = set()
        for k, t in enumerate(tables):
            start, n = t.descriptors[1]
            hits = 0
            for j in range(start, start + n * 12, 12):
                x, h, z = struct.unpack_from("<3f", b, j)
                if not self.vertex((x, -z)):
                    continue
                require(near(h, self.floor) or near(h, self.roof))
                seen.add((round(x, 7), round(h, 7), round(z, 7)))
                nx, ny = self.move(x, -z, target)
                struct.pack_into("<3f", out, j, nx, h, -ny)
                hits += 1
            if not hits:
                continue
            if hits == n == 4:
                sides += 1
                i = t.end + 12
                box = list(struct.unpack_from("<10d", b, i))
                for a in (3, 6):
                    require(self.vertex((box[a], -box[a + 2])))
                    x, y = self.move(box[a], -box[a + 2], target)
                    box[a], box[a + 2] = x, -y
                box[:3] = [(x + y) / 2 for x, y in zip(box[3:6], box[6:9])]
                box[-1] = math.dist(box[3:6], box[6:9]) / 2
                struct.pack_into("<10d", out, i, *box)
            else:
                require(4 <= hits < n)
                skins += 1
            end = tables[k + 1].start - 40 if k + 1 < len(tables) else len(b)
            for position in self.x:
                x = struct.unpack("<f", struct.pack("<f", position))[0]
                for m in re.finditer(
                    re.escape(struct.pack("<d", x)), b[t.end + 92 : end]
                ):
                    i = t.end + 92 + m.start()
                    if i + 24 > end:
                        continue
                    _, h, z = struct.unpack_from("<3d", b, i)
                    if not self.vertex((x, -z)) or not (
                        near(h, self.floor) or near(h, self.roof)
                    ):
                        continue
                    nx, ny = self.move(x, -z, target)
                    # The display stores edge vertices rounded to single precision.
                    struct.pack_into(
                        "<3d",
                        out,
                        i,
                        *struct.unpack("<3f", struct.pack("<3f", nx, h, -ny)),
                    )
                    lines += 1
        require(
            sides == 4 and skins == 2 and len(seen) == 8 and lines == 24,
            f"显示轮廓验证未通过。壁面 {sides}，表面 {skins}，边端点 {lines}。",
        )
        return bytes(out)


def detect(s):
    b = s[FEATURES]
    require(
        len(b) < 3_000_000
        and b.count(b"moProfileFeature_c") == 1
        and b.count(b"moExtrusion_c") == 1
    )
    start = b.index(b"moProfileFeature_c")
    end = b.index(b"moExtrusion_c")
    require(0 < start < end and s[BODY][:4])
    dims = {}
    for m in re.finditer(
        rb"\xff\xfe\xff([\x02-\x06])(D\x00(?:[0-9]\x00)+)", b[start:end]
    ):
        if m[1][0] != len(m[2]) // 2:
            continue
        pos = start + m.end()
        if b[pos + 16 : pos + 20] == bytes.fromhex("fffeff00"):
            key = m[2].decode("utf-16le")
            # History is not ordered on disk. Select the newest parameter ID.
            if (
                key not in dims
                or struct.unpack_from("<I", b, pos + 33)[0]
                > struct.unpack_from("<I", b, dims[key] + 11)[0]
            ):
                dims[key] = pos + 22
    choices = {}
    index = 0
    for m in re.finditer(MARK, b[start:end]):
        mark = start + m.start() - 8
        if (
            mark < start + 218
            or b[mark - 4 : mark] != bytes.fromhex("ffffffff")
            or b[mark + 32 : mark + 36] != bytes.fromhex("fffeff00")
        ):
            continue
        index += 1
        size = double(b, mark)
        key = f"D{index}"
        if (
            key not in dims
            or not 1e-5 < size < 0.5
            or not near(size, double(b, mark + 24))
            or not near(size, double(b, dims[key]))
        ):
            continue
        points = corners(b, mark)
        x = bounds([p[0] for p in points])
        y = bounds([p[1] for p in points])
        if not all(math.isfinite(v) for p in points for v in p):
            continue
        if not (
            near(sum(x), 0) and x[1] > 1e-5 and y[1] - y[0] > 1e-5 and y[0] * y[1] > 0
        ):
            continue
        if not all(any(equal(p, q) for p in points) for q in itertools.product(x, y)):
            continue
        for axis, (lo, hi) in enumerate((x, y)):
            if (
                near(hi - lo, size)
                and near(points[0][axis], points[1][axis])
                and near(points[2][axis], points[3][axis])
            ):
                identifier = tuple(round(v, 10) for v in (*x, *y))
                choices.setdefault(identifier, {})[key] = (axis, size, dims[key], mark)
    valid = []
    for (x0, x1, y0, y1), fields in choices.items():
        if sorted(t[0] for t in fields.values()) != [0, 1]:
            continue
        op = Opening((x0, x1), (y0, y1), 0, 0, fields, [])
        for x in op.x:
            for at in walk_numbers(b, x):
                if start < at < end - 16 and op.vertex(
                    struct.unpack_from("<2d", b, at)
                ):
                    op.offsets.append(at)
        # A separate locating dimension fixes the high end of the slot.
        first = min(row[2] for row in fields.values())
        nodes = [i for i in op.offsets if i < first]
        if len(nodes) != 4 or len(op.offsets) != 14:
            continue
        extra = [
            i
            for i in op.offsets
            if i not in nodes
            and all(not 146 <= row[3] - i <= 218 for row in fields.values())
        ]
        if len(extra) != 2 or not all(near(double(b, i + 8), y1) for i in extra):
            continue
        heights = []
        for t in iter_tables(s[DISPLAY]):
            pos, n = t.descriptors[1]
            if n != 4:
                continue
            pts = list(struct.iter_unpack("<3f", s[DISPLAY][pos : pos + 48]))
            if all(op.vertex((x, -z)) for x, h, z in pts):
                heights.extend(h for x, h, z in pts)
        if len(heights) != 16:
            continue
        op.floor, op.roof = bounds(heights)
        if op.roof - op.floor > 1.0e-6:
            valid.append(op)
    require(len(valid) == 1, "未找到有双向尺寸、定位标注和四个平面槽壁的独立矩形通槽。")
    return valid[0]
