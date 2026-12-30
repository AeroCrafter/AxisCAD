"""SP5 parametric operation records generated from solved source sketches.

Layouts are read only from the user’s verified tutorial set. Native IDs,
wire order, operands and dimensions are allocated for the current part.
"""

import hashlib
import math
import struct
from dataclasses import dataclass, field
from pathlib import Path
from xml.etree import ElementTree as ET

import SWArchive2025 as archive
import SWBody2025 as body
import SWPrism2025 as prism
from SWDesign2025 import KEYWORDS, check, text, unique
from SWProgram2025 import Owner, Step, number, put16, put32, short, tag

LAYOUTS = {
    "loft": (
        "floxpress/ball valve/Handle.sldprt",
        538022,
        "9cb93942df187887e70b3170013772237e44074d66945fcb41d67205a80acc71",
    ),
    "fillet": (
        "motionstudies/redundancies/connector.sldprt",
        87019,
        "9a7f35ee80f584d2c49f1044b06322248d3b00ea1bd7b44268ec2e158e26574d",
    ),
    "turnbase": (
        "routing-pipes/filter.sldprt",
        303007,
        "7b9958f610c4e927be76a958d0da8c2ac18ff8890eaeea846eaad0aa58cc42f1",
    ),
    "line": ("api/pad_1.sldprt", 145123, "6d5971b4e806657e4ad702de419d729c034f1a47380bc0bb662e0ee4afcf19db"),
    "wheel": (
        "AutoCAD/flange.sldprt",
        133537,
        "d46d87cd9c01a27e9b9909bdeca8be50e30cf07ba15b872728aec5629404fbba",
    ),
}


def verified(path, kind):
    relative, size, digest = LAYOUTS[kind]
    msg = "缺少多特征写入所需的 SP5 文件 " + relative + "。请在写入设置中选择 samples/tutorial。"
    check(path.is_file() and not path.is_symlink() and path.stat().st_size == size, msg)
    data = path.read_bytes()
    check(hashlib.sha256(data).hexdigest() == digest, msg)
    return data


def installation(source):
    pending = {}
    for kind, (relative, _, _) in LAYOUTS.items():
        path = source / relative
        if path.is_file():
            pending["op-" + kind + ".sldprt"] = verified(path, kind)
    can = source / "can.sldasm"
    if not can.exists() and source.name.lower() == "tutorial":
        can = source.parent / "introsw" / "can.sldasm"
    if can.is_file():
        pending["op-coax.sldasm"] = coax_layout(can)
    return pending


def coax_layout(path):
    check(
        path.is_file() and not path.is_symlink() and path.stat().st_size == 95281,
        "同心配合需要 samples/introsw/can.sldasm。",
    )
    data = path.read_bytes()
    check(
        hashlib.sha256(data).hexdigest()
        == "512ccb3e4ad21c7c424435d21bc921788dd916ab09284d105303057b4b985a01",
        "同心配合样件版本不符。",
    )
    return data


def layout(w, folder, kind):
    data = verified(folder / ("op-" + kind + ".sldprt"), kind)
    return bytearray(w.read_document_bytes(data).streams()[w.FEATURES])


def declare(name):
    return b"\xff\xff\x01\x00" + short(len(name)) + name.encode("ascii")


@dataclass
class Node:
    uid: int
    title: str
    kind: str
    role: str
    parents: list = field(default_factory=list)
    dims: dict = field(default_factory=dict)


def stamp(i):
    return 1298483671 + i


class Tree:
    """One active configuration. Keep archive object slots distinct from persistent IDs."""

    def __init__(self, w, s):
        self.w = w
        self.seed = bytearray(s[w.FEATURES])
        check(len(self.seed) == 11560)
        self.f = self.seed[:6011]
        self.nodes = []
        self.slots = []
        self.used = {"origin", "front plane", "top plane", "right plane", "annotations", "equations"}
        self.next = 175
        self.counts = []

    def push(self, title, kind, role, parents=(), dims=None, uid=None):
        uid = uid or (18 if not self.nodes else 64 + len(self.nodes))
        node = Node(uid, unique(title, self.used), kind, role, list(parents), dims or {})
        self.nodes.append(node)
        return node

    def sketch(self, points, z, title, rotation=None, axis=None):
        i = len(self.nodes)
        check(3 <= len(points) <= 4096 and all(math.isfinite(k) for p in points for k in p))
        node = self.push(title, "moProfileFeature_c", "Sketch")
        step = Step(node.uid, 0, [points], z, 0.01, False, False)
        chunk = prism.features(self.w, self.seed.copy(), step.bounds(self.w), [points])
        end = chunk.index(b"moExtrusion_c") - 6
        sk = chunk[6035:end]
        put32(sk, 28, node.uid)
        put32(sk, 60, 569 + i)
        self.w.put(sk, len(sk) - 47, -z)
        if rotation is not None:
            # Plane axes and local origin in the sketch placement transform.
            put32(sk, len(sk) - 78, 3)
            put32(sk, len(sk) - 68, 2)
            sk[-64:-63] = bytes([1]) + struct.pack("<9d", *rotation)
        if axis:
            n = len(points)
            # Add a construction line with two dedicated end points. It must
            # not enter the closed chain consumed as the solid section.
            base = 6214 - 6035
            last = base + 2 + 178 + (n - 1) * 162
            check(archive.word(sk, last + 2) == n + 1)
            first = last + 96
            line = self.seed[6976:7068]
            put32(line, 4, n + 1)
            put32(line, 8, n + 1)
            put16(line, 41, 2)
            put16(line, 76, n)
            put16(line, 78, n + 1)
            put16(sk, last + 2, n + 2)
            put16(sk, base, n + 2)
            sk[first + 92 * n : first + 92 * n] = line
            pts = bytearray()
            for j, xy in enumerate(axis):
                point = self.seed[6394:6556]
                put32(point, 8, n + j + 1)
                self.w.put(point, 78, *xy)
                put16(point, 96, 1)
                put16(point, 100, n + 1)
                del point[110:122]
                pts += point
            sk[last:last] = pts
            settings = first + 92 * n + 92 + 300 + 54
            for at, v in zip(
                (settings + 2 + 55 * (step.changes() - 2 * (n - 4) + 4) + 34 + i * 4 for i in range(3)),
                (n + 2, n + 3, n + 2),
            ):
                if archive.uint(sk, at) == n + 1:
                    put32(sk, at, v)
            self.next += 2
        if not i:
            self.f += declare("moProfileFeature_c")
            self.next += 1
            self.chain = 192 + step.changes()
        else:
            self.f += tag(175)
            for key, slot in [(b"moSketchChain_c", self.chain), (b"sgLineHandle", 179)]:
                at = sk.index(key)
                sk[at - 6 : at + len(key)] = tag(slot)
        self.slots.append(self.next)
        self.next += 19 + step.changes() + (2 if not i else 0)
        self.counts.append(len(points))
        sk[2:20] = text(node.title)
        self.f += sk
        return node

    def loft(self, source, sections, titles):
        parents = []
        n = len(sections)
        check(2 <= n <= 64)
        for idx, (z, points) in enumerate(sections):
            parents.append(self.sketch(points, z, titles[idx]).uid)
        uid = 24
        node = self.push(source["name"], "moBlend_c", "Loft", parents, uid=uid)
        r = source["record"]
        check(r.startswith(declare(node.kind)) and r[320:345] == declare("moGeneralCurveRef_w"))
        # The input list contains object numbers. Each section also carries
        # its persistent feature number and creation time in the profile ref.
        put32(r, 31, uid)
        put32(r, 73, 569 + n)
        put32(r, 204, 101)
        put16(r, 246, 0x8000 + 99)
        self.f += (
            r[:17] + text(node.title) + r[23:49] + short(n) + b"".join(map(short, self.slots)) + r[61:314]
        )
        self.f += number(n) + short(n)
        curveclass = self.next + 4
        for idx, parent in enumerate(parents):
            self.f += declare("moGeneralCurveRef_w") if not idx else tag(curveclass)
            self.f += declare("moCompProfile_c") if not idx else tag(curveclass + 2)
            part = r[347:531]
            put32(part, 85, parent)
            put32(part, 89, stamp(idx))
            self.f += part
        self.f += r[1283:1287]
        self.f += number(1) * n + number(0) * n
        for z, points in sections:
            self.f += struct.pack("<3d", *points[0], z)
        self.f += number(1) * n + r[1467:1592]

    def revolve(self, info):
        points = info["points"]
        z0, z1 = min(q[1] for q in points), max(q[1] for q in points)
        axis = ((0, z0), (0, z1))
        profile = self.sketch(points, 0, info["title"], rotation=(1, 0, 0, 0, 0, -1, 0, 1, 0), axis=axis)
        node = self.push(
            info["name"], "moRevolution_c", "Revolve", [profile.uid], {"D1": (math.tau, "rad")}, 24
        )
        r = info["record"]
        check(r.startswith(declare(node.kind)) and r[362:379] == declare("moLineRef_w"))
        # Input, atom, owner and axis. The donor's angular dimension and
        # handle classes have already been declared earlier in that file.
        put32(r, 58, node.uid)
        put16(r, 78, self.slots[0])
        put32(r, 92, 570)
        put16(r, 211, 58)
        put16(r, 243, self.next + 1)
        put16(r, 251, self.next + 1)
        r[273:275] = tag(99)
        r[350:352] = tag(95)
        r[381:383] = tag(43)
        put32(r, 466, profile.uid)
        put32(r, 470, stamp(0))
        put32(r, 486, 16)
        put32(r, 490, len(points) + 1)
        self.w.put(r, 558, z1 - z0)
        self.w.put(r, 574, z0)
        put32(r, 1439, 19)
        for at in (1428, 1942, 1966):
            self.w.put(r, at, math.tau)
        # Parameter class after the angle, and the line reference in the
        # sketch are local to this feature stream.
        for at, name in (
            (1986, "moFavoriteHandle_c"),
            (1394, "moAngleParameter_c"),
            (687, "moDisplayAngularDim_c"),
            (474, "sgLineHandle"),
            (379, "moCompSketchEntHandle_c"),
        ):
            r[at : at + 2] = tag(179) if at == 474 else declare(name)
        r[22:50] = text(node.title)
        self.f += r

    def finish(self, s):
        w = self.w
        put16(self.f, 4, 18 + len(self.nodes))
        s[w.FEATURES] = self.f
        for k in ("Header2", w.CONFIG + "-ModelHeader"):
            d = s[k]
            check(len(d) == 2733 and archive.word(d, 229) == 27)
            rows = bytearray()
            for i, node in enumerate(self.nodes):
                row = d[1628:1662]
                put32(row, 12, stamp(i))
                rows += number(node.uid) + text(node.title) + row
            put16(d, 229, 25 + len(self.nodes))
            put16(d, 2430, 0x8000 + 73 + 2 * (len(self.nodes) - 2))
            d[1606:1730] = rows
        for k in (w.MANAGER, w.DISPLAY):
            s[k] = s[k].replace(text("Boss-Extrude1"), text(self.nodes[-1].title))
        definition = s["Contents/Definition"]
        new = max(64, max(node.uid for node in self.nodes) + 1)
        put32(definition, 0, new)
        put32(definition, 8, new)
        xml = s[KEYWORDS]
        at = xml.index(b"<?xml")
        root = ET.fromstring(xml[at:])
        for el in list(root):
            if el.get("id") in ("18", "24"):
                root.remove(el)
        for node in self.nodes:
            is_sketch = node.role == "Sketch"
            el = ET.SubElement(root, "Sketch" if is_sketch else "Feature", id=str(node.uid), Name=node.title)
            if not is_sketch:
                el.set("Type", node.role)
            if node.parents:
                el.set("DissectableChildren", ",".join(map(str, node.parents)))
            for name, (value, unit) in node.dims.items():
                val = value * 1000 if unit == "m" else math.degrees(value) if unit == "rad" else value
                ET.SubElement(el, "Dimension", Name=name).text = format(val, ".12g")
        s[KEYWORDS] = (
            xml[:at] + b'<?xml version="1.0" encoding="UTF-8"?>\r\n' + ET.tostring(root, encoding="utf-8")
        )


def write(w, folder, item, filename):
    doc, s = w.sample(folder, "box")
    offset = item["offset"]
    box = w.bounds(*[[v / 1000 - t for v, t in zip(item[k], offset)] for k in ("low", "high")])
    w.model_bounds(s, box)
    w.ref_planes(s, "box", box)
    tree = Tree(w, s)
    info = item["recipe"]
    if info["kind"] == "revolve":
        tree.revolve(info)
    else:
        tree.loft(info, info["sections"], info["titles"])
    topology = body.Topology(*item["mesh"])
    owners = []
    for i, (normal, loops, tris) in enumerate(topology.faces):
        if info["kind"] == "revolve":
            points = info["points"]
            if len(normal) == 4:
                pos = normal[2]
                matches = [
                    j + 1
                    for j, (a, b) in enumerate(zip(points, points[1:] + points[:1]))
                    if max(abs(abs(p[0]) - pos) for p in (a, b)) < 1e-8
                ]
            else:
                z = topology.circles[loops[0][0]][0][2]
                matches = [
                    j + 1
                    for j, (a, b) in enumerate(zip(points, points[1:] + points[:1]))
                    if max(abs(p[1] - z) for p in (a, b)) < 1.0e-8
                ]
            check(len(matches) == 1, "旋转面的轮廓引用不唯一。")
            edge = matches[0]
            owners.append(Owner((74, 24, stamp(1), 0, edge), f"moFromSktEntSurfIdRep_c,24,{edge}, \n"))
        elif i >= len(topology.faces) - 2:
            end = int(i == len(topology.faces) - 2)
            owners.append(
                Owner((77, 24, stamp(len(tree.nodes) - 1), 0, end), f"moSimpleSurfIdRep_c,24,{end}, \n")
            )
        else:
            # Locate the corresponding straight section segment on this
            # side, independently of display triangle/face ordering.
            origin = topology.vertices[loops[0][0]]
            levels = info["sections"]
            heights = [topology.vertices[j][2] for j in loops[0]]
            edge = None
            for z, ring in levels:
                if not min(heights) - 1.0e-8 <= z <= max(heights) + 1.0e-8:
                    continue
                for j, (p, q) in enumerate(zip(ring, ring[1:] + ring[:1]), 1):
                    if all(abs(body.dot(normal, body.sub((*xy, z), origin))) < 1.0e-8 for xy in (p, q)):
                        edge = j
                        break
                if edge:
                    break
            check(edge, "放样侧面无法对应到源截面。")
            owners.append(
                Owner((74, 24, stamp(len(tree.nodes) - 1), 0, edge), f"moFromSktEntSurfIdRep_c,24,{edge}, \n")
            )
    s[w.BODY] = prism.solid(w, s[w.BODY], topology, owners)
    s[w.DISPLAY] = prism.display(w, s[w.DISPLAY], topology, box, owners)
    tree.finish(s)
    w.part_name(s, filename)
    d = bytes(s[w.DISPLAY])
    mesh = w.mesh_from_tables(d, list(w.iter_tables(d)))
    w.thumbnail(s, [(mesh, (0.0, 0.0, 0.0))])
    data = archive.pack(doc, s)
    check(w.read_document_bytes(data).streams() == s)
    view = w.read_saved_mesh(w.read_blocks(data))
    w.verify_mesh(view, box, "polyhedron", 0)
    item["generated"] = tree.nodes
    return data, box, offset, view, d


def prepare(w, folder, item, group, assembly):
    op, source = group[0]
    section = op.get("section") or {}
    check(
        not op["parameters"].get("merge") and not op["parameters"].get("subtract"),
        "旋转和放样需作为首个实体特征。",
    )
    if op["kind"] == "revolve":
        item = item.get("analyticBoundary", item)
    check(not item.get("rounds"), "截面曲线尚未支持。")
    check(not item.get("faceted"), "曲面分面不能用于原生特征写入。")
    check(item["kind"] == "polyhedron", "原生截面没有对应的精确边界。")
    offset = (
        tuple((x + y) / 2000 for x, y in zip(item["low"], item["high"]))[:2] + (item["low"][2] * 0.001,)
        if assembly
        else (0.0, 0.0, 0.0)
    )
    vertices, faces, _, circles = body.geometry(item, False)
    vertices = [body.sub(p, offset) for p in vertices]
    if op["kind"] == "revolve":
        p = op["parameters"]
        check(
            circles and section.get("meridian") and math.isclose(p.get("angle", 360), 360),
            "旋转目前要求整周、沿 Z 轴的直线台阶轮廓。",
        )
        pivot = section["pivot"]
        origin = (pivot[0] * 0.001, pivot[1] * 0.001, 0.0)
        check(assembly or math.hypot(*origin[:2]) < 1e-8, "旋转轴需经过原点。")
        z0 = min(q[2] for q in section["meridian"]) * 0.001 if assembly else 0.0
        points = [((x - pivot[0]) * 0.001, z * 0.001 - z0) for x, y, z in section["meridian"]]
        check(
            math.isclose(max(p[1] for p in points), item["high"][2] * 0.001 - offset[2], abs_tol=1e-8),
            "旋转轴方向或组件变换不支持。",
        )
        check(
            all(
                abs(a[0] - b[0]) < 1e-8 or abs(a[1] - b[1]) < 1e-8
                for a, b in zip(points, points[1:] + points[:1])
            ),
            "旋转曲面需要水平或竖直的母线。",
        )
        check(
            all(
                abs(t[0][0] - offset[0]) < 1e-8 and abs(t[0][1] - offset[1]) < 1e-8 for t in circles.values()
            ),
            "旋转轴与实体圆心不符。",
        )
        circles = {k: (body.sub(c, offset), n, r) for k, (c, n, r) in circles.items()}
        recipe = dict(
            kind=op["kind"],
            name=op["name"],
            title=source["name"] if source else "旋转草图",
            points=points,
            record=layout(w, folder, "turnbase")[25185:27651],
        )
        return dict(item, kind="profile", mesh=(vertices, faces, circles), offset=offset, recipe=recipe)
    top = max(
        (i for i, (n, _, _) in enumerate(faces) if len(n) == 3 and n[2] > 0.999999),
        key=lambda i: vertices[faces[i][1][0][0]][2],
    )
    lower = min(
        (i for i, (n, _, _) in enumerate(faces) if len(n) == 3 and n[2] < -0.999999),
        key=lambda i: vertices[faces[i][1][0][0]][2],
    )
    ordered = [f for i, f in enumerate(faces) if i not in (top, lower)] + [faces[top], faces[lower]]
    profiles = section.get("profiles", [])
    check(2 <= len(profiles) <= 64 and not circles, "需要至少两个平行的直线放样截面。")
    levels = []
    origin = offset
    if assembly:
        x, y, z = zip(*(p for ring in profiles for p in ring))
        origin = ((min(x) + max(x)) * 0.0005, (min(y) + max(y)) * 0.0005, min(z) * 0.001)
    for ring in profiles:
        check(
            len(ring) >= 3 and all(abs(p[2] - ring[0][2]) < 1e-7 for p in ring), "放样截面需要平行于 XY 面。"
        )
        levels.append(
            (
                ring[0][2] * 0.001 - origin[2],
                [(x * 0.001 - origin[0], y * 0.001 - origin[1]) for x, y, z in ring],
            )
        )
    check(all(b[0] > a[0] for a, b in zip(levels, levels[1:])), "放样截面应按高度递增。")
    titles = op.get("titles") or ["截面草图" + str(i + 1) for i in range(len(levels))]
    check(len(titles) == len(levels))
    recipe = dict(
        kind=op["kind"],
        name=op["name"],
        record=layout(w, folder, "loft")[47438:49030],
        sections=levels,
        titles=titles,
    )
    return dict(item, recipe=recipe, kind="profile", mesh=(vertices, ordered), offset=offset)


@dataclass
class Pattern:
    feature: int
    title: str
    polar: bool
    count: int
    increment: float
    center: tuple

    @classmethod
    def from_group(cls, group, offset):
        step = group[-1][0]
        p = step["parameters"]
        polar = step["kind"] == "radial"
        check(
            p.get("patternFeature") == 1
            and group[-2][0]["id"] == step["other"]
            and group[-2][0]["kind"] == "cut",
            "阵列必须引用前一步切除。",
        )
        count = int(p.get("count", 4))
        check(2 <= count <= 300 and count == p.get("count", 4))
        if polar:
            check(
                p.get("axis", 0) == 0 and math.isclose(p.get("angle", 360), 360),
                "圆周阵列需要完整一周并绕 Z 轴。",
            )
            step_size = math.tau
        else:
            check(
                p.get("rows", 1) == 1 and p.get("dy", 0) == p.get("dz", 0) == 0 and p.get("dx", 30) > 0,
                "线性阵列目前支持沿 X 正向的一排特征。",
            )
            step_size = p.get("dx", 30) * 0.001
        name = unique(step["name"], {x["name"].casefold() for pair in group[:-1] for x in pair if x})
        return cls(
            77,
            name,
            polar,
            count,
            step_size,
            (p.get("x", 0) * 0.001 - offset[0], p.get("y", 0) * 0.001 - offset[1]),
        )

    def xml(self, root):
        entry = ET.SubElement(
            root,
            "Feature",
            id=str(self.feature),
            Type="CirPattern" if self.polar else "LPattern",
            Name=self.title,
        )
        ET.SubElement(entry, "Dimension", Name="D1").text = str(self.count)
        ET.SubElement(entry, "Dimension", Name="D3").text = format(
            math.degrees(self.increment) if self.polar else self.increment * 1000, ".12g"
        )

    def owners(self, program, topology):
        from dataclasses import replace

        from SWProgram2025 import Program, face_owners

        steps = program.steps.copy()
        seed = steps[-1]

        def move(x, y):
            if not self.polar:
                return x + i * self.increment, y
            a, b = self.center
            t = i * self.increment / self.count
            return a + (x - a) * math.cos(t) - (y - b) * math.sin(t), b + (x - a) * math.sin(t) + (
                y - b
            ) * math.cos(t)

        for i in range(1, self.count):
            rings = [[move(x, y) for x, y in ring] for ring in seed.rings]
            steps.append(replace(seed, rings=rings, feature=200 + i))
        output = []
        used = set()
        for owner in face_owners(Program(steps), topology):
            k = owner.key
            if k[1] < 200:
                output.append(owner)
                continue
            i = k[1] - 200
            used.add(i)
            prefix = (
                (52, self.feature, stamp(2), 0, i) if self.polar else (57, self.feature, stamp(2), 0, i, 0)
            )
            suffix = (k[0], seed.feature, stamp(1), 0, *k[4:])
            label = "moCirPatternSurfIdRep_c" if self.polar else "moLPatternSurfIdRep_c"
            child = (
                owner.label.strip()
                .rstrip(",")
                .replace("," + str(k[1]) + ",", "," + str(seed.feature) + ",", 1)
            )
            output.append(
                Owner(
                    prefix + suffix,
                    label + f",{self.feature},{i}," + ("" if self.polar else "0,") + f"<{child}>, \n",
                )
            )
        check(len(used) == self.count - 1, "阵列实例不能逐个对应到实际加工面。")
        return output

    def encode(self, w, folder, seed_slot, cursor, change, inc, shift):
        check(0 < seed_slot < 32767 and cursor < 32600)
        if self.polar:
            row = layout(w, folder, "wheel")[101904:]
            check(len(row) == 4085 and row.startswith(declare("moCirPattern_c")))
            # The parent list refers to the seed object, not the feature ID.
            put32(row, 56, self.feature)
            for at in (321, 327, 342, 543):
                row[at : at + 2] = tag(95 + shift)
            put16(row, 325, seed_slot)
            put32(row, 1321, self.count)
            put32(row, 1328, self.feature - 3)
            put32(row, 3081, self.feature - 1)
            for at in (1695, 1719):
                w.put(row, at, self.count)
            for at in (3070, 3512):
                w.put(row, at, self.increment)
            w.put(row, 2309, *self.center, 0)
            row[2146:2148] = tag(43)
            for at, slot in ((1131, 240), (1731, 247), (2921, 240), (3548, 247)):
                row[at : at + 2] = tag(slot + inc + shift)
            row[3036:3038] = declare("moAngleParameter_c")
            row[3030:3032] = declare("AngleDim_c")
            row[2367:2369] = declare("moDisplayAngularDim_c")
            row[2123:2125] = declare("moLineRef_w")
            row[253:255] = tag(99 + shift)
            row[22:48] = text(self.title)
        else:
            row = layout(w, folder, "line")[41949:]
            check(len(row) == 7715 and row.startswith(declare("moLPattern_c")))
            for at in (18, 1582, 3083, 4820, 6317):
                row[at : at + 2] = tag(4)
            put32(row, 50, self.feature)
            for at in (610, 616, 631, 832):
                row[at : at + 2] = tag(95 + shift)
            put16(row, 614, seed_slot)
            put32(row, 1614, self.count)
            for at in (1988, 2012):
                w.put(row, at, self.count)
            for at in (3115, 3505, 3529, 3675, 3699):
                w.put(row, at, self.increment)
            for j, at in enumerate((1621, 3126, 4859, 6360)):
                put32(row, at, self.feature - 4 + j)
            for at in (366, 386, 410, 430, 454, 7388, 7408, 7432, 7452):
                put32(row, at, 24)
                put32(row, at + 4, stamp(0))
                put16(row, at - 2, 209 + change + shift)
            for at in (
                318,
                358,
                362,
                378,
                382,
                402,
                406,
                422,
                426,
                446,
                450,
                7380,
                7384,
                7400,
                7404,
                7424,
                7428,
                7444,
                7448,
            ):
                row[at : at + 2] = tag(archive.word(row, at) - 0x8000 - 67 + change + shift)
            for at, slot in (
                (1424, 240),
                (2024, 247),
                (2408, 238),
                (2966, 240),
                (3075, 242),
                (3081, 244),
                (3711, 247),
                (4703, 240),
                (5262, 247),
                (5646, 238),
                (6200, 240),
                (6309, 242),
                (6315, 244),
                (6791, 247),
            ):
                row[at : at + 2] = tag(slot + inc + shift)
            row[233:235] = row[7254:7256] = tag(43)
            row[231:233] = tag(seed_slot + 2)
            row[542:544] = tag(99 + shift)
            for at, delta in ((4149, 21), (4812, 24), (4818, 26)):
                row[at : at + 2] = tag(cursor + delta)
            row[7340:7342] = declare("moEdgeRef_c")
            row[7252:7254] = declare("moCompEdge_c")
            row[20:42] = text(self.title)
        return row


def plan_job(w, folder, job, design):
    from dataclasses import replace

    from SWProgram2025 import Program
    from SWProgram2025 import prepare as extrusions
    from SWRolling2025 import Fillet

    items = list(job["parts"])
    for i, group in enumerate(design.groups):
        if not group:
            continue
        kinds = [op["kind"] for op, _ in group]
        item = items[i]
        check("recipe" not in item and "program" not in item and "generated" not in item)
        try:
            if kinds in (["loft"], ["revolve"]):
                items[i] = prepare(w, folder, item, group, job["assembly"])
            elif kinds in (["pad", "cut", "linear"], ["pad", "cut", "radial"]):
                only = replace(design, groups=[group[:-1]])
                result = extrusions(dict(job, parts=[item]), only)["parts"][0]
                check("program" in result, "阵列需要精确的拉伸和切除轮廓。")
                result["program"].post = Pattern.from_group(group, result["offset"])
                items[i] = result
            elif kinds == ["pad", "fillet"] and item.get("rounds"):
                op = group[0][0]
                check(op.get("section") and not item.get("faceted"), "圆角需要原始直线截面。")
                v, faces, _, arcs = body.geometry(item, False)
                low, high = item["low"], item["high"]
                move = (
                    ((low[0] + high[0]) * 0.0005, (low[1] + high[1]) * 0.0005, low[2] * 0.001)
                    if job["assembly"]
                    else (0.0, 0.0, 0.0)
                )
                origin = move
                if job["assembly"]:
                    xs, ys = zip(*(q for loop in op["section"]["rings"] for q in loop))
                    origin = (
                        (min(xs) + max(xs)) * 0.0005,
                        (min(ys) + max(ys)) * 0.0005,
                        op["section"]["height"] * 0.001,
                    )
                program = Program.make([op], origin)
                check(
                    abs(program.steps[0].z) < 1e-8 and program.steps[0].depth > 0,
                    "圆角首个拉伸需要从 XY 正向生成。",
                )
                program.post = Fillet(group[-1][0], op)
                faces.sort(
                    key=lambda face: (
                        0 if len(face[0]) == 4 or abs(face[0][2]) < 1e-8 else (1 if face[0][2] > 0 else 2)
                    )
                )
                mesh = (
                    [body.sub(p, move) for p in v],
                    faces,
                    {k: (body.sub(c, move), radius) for k, (c, radius) in arcs.items()},
                )
                items[i] = dict(item, program=program, kind="profile", mesh=mesh, offset=move)
            elif set(kinds) & {"loft", "revolve", "linear", "radial", "fillet"} and design.strict:
                raise ValueError("暂不能组合写入 " + "、".join(op["name"] for op, _ in group))
        except ValueError:
            if design.strict or item.get("rounds"):
                raise
    return dict(job, parts=items)


def verify_generated(w, data, item):
    import subprocess
    import tempfile

    from NativeFeatureReader import reader

    streams = w.read_document_bytes(data).streams()
    nodes = item.get("generated", [])
    post = getattr(item.get("program"), "post", None)
    if post:
        if isinstance(post, Pattern):
            kind = "moCirPattern_c" if post.polar else "moLPattern_c"
            dims = {"D1": (post.count, "count"), "D3": (post.increment, "rad" if post.polar else "m")}
            nodes = [Node(post.feature, post.title, kind, "Pattern", [70], dims)]
        else:
            nodes = [Node(post.feature, post.title, "Fillet_c", "Fillet", [], {"D1": (post.radius, "m")})]
    for node in nodes:
        check(
            text(node.title) in streams[w.FEATURES]
            and number(node.uid) + text(node.title) in streams["Header2"]
        )
    exe = reader()
    if not exe or not nodes:
        return
    with tempfile.TemporaryDirectory() as temp:
        path = Path(temp) / "body.SLDPRT"
        path.write_bytes(data)
        raw = subprocess.run(
            [exe, "--sketches", "--dimensions", path], capture_output=True, timeout=45, check=True
        ).stdout
    rows = [line.split("\t") for line in raw.decode("utf8").splitlines()]
    for node in nodes:
        entries = [row for row in rows if len(row) > 2 and row[1] == str(node.uid)]
        check(
            any(row[0] == "feature" and row[2:5] == [node.title, node.kind, "active"] for row in entries),
            node.title + " 的原生状态或特征类型不符。",
        )
        if node.parents:
            actual = [int(row[2]) for row in entries if row[0] in ("uses sketch", "repeats")]
            check(actual == node.parents, node.title + " 的截面或源特征引用丢失。")
        for key, (value, unit) in node.dims.items():
            check(
                any(
                    row[0] == "dimension"
                    and row[2] == key
                    and row[4] == unit
                    and math.isclose(float(row[3]), value, abs_tol=1e-10)
                    for row in entries
                ),
                node.title + " 的 " + key + " 驱动标注无法回读。",
            )
        if node.kind == "Fillet_c":
            actual = [tuple(int(v.split()[-1]) for v in row[2:4]) for row in entries if row[0] == "edge"]
            check(actual == post.edges, "圆角选择边回读不一致。")
