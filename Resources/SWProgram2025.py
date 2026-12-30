"""Compile a sequence of solved planar sketches into SP5 feature records.

All positions in a section are from the modelling kernel, before the Boolean.
The solid is a separately evaluated result. It never supplies sketch loops.
"""

import math
import struct
from dataclasses import dataclass
from xml.etree import ElementTree as ET

import SWArchive2025 as archive
import SWBody2025 as body
import SWPrism2025 as prism
from SWDesign2025 import KEYWORDS, check, text


def short(x):
    check(0 <= x <= 65535)
    return struct.pack("<H", x)


def number(x):
    return struct.pack("<I", x)


def put16(data, pos, x):
    data[pos : pos + 2] = short(x)


def put32(data, pos, x):
    data[pos : pos + 4] = number(x)


def tag(slot):
    check(0 < slot < 0x7FFF, "原生特征对象数超出短引用表容量。")
    return short(0x8000 + slot)


@dataclass
class Step:
    sketch: int
    feature: int
    rings: list
    z: float
    depth: float
    cut: bool
    through: bool

    def bounds(self, w):
        xs, ys = zip(*(p for poly in self.rings for p in poly))
        return w.bounds([min(xs), min(ys), 0.0], [max(xs), max(ys), abs(self.depth)])

    def changes(self):
        n = sum(len(r) for r in self.rings)
        rules = sum(
            abs(p[0] - q[0]) < 1e-12 or abs(p[1] - q[1]) < 1e-12
            for loop in self.rings
            for p, q in zip(loop, loop[1:] + loop[:1])
        )
        return 2 * (n - 4) + rules - 4 + len(self.rings) - 1

    def sketch_name(self):
        return "Sketch" + str(self.sketch)

    def feature_name(self):
        return ("Cut-Extrude" if self.cut else "Boss-Extrude") + str(self.feature)


@dataclass
class Program:
    steps: list
    post: object = None

    @classmethod
    def make(cls, ops, origin):
        steps = []
        for i, op in enumerate(ops):
            p = op["parameters"]
            section = op["section"]
            rings = [
                [(x * 0.001 - origin[0], y * 0.001 - origin[1]) for x, y in ring] for ring in section["rings"]
            ]
            check(rings and all(3 <= len(loop) <= 4096 for loop in rings))
            sketch = 18 if i == 0 else 64 + 7 * (i - 1)
            cut = op["kind"] == "cut"
            step = Step(
                sketch,
                sketch + 6,
                rings,
                section["height"] * 0.001 - origin[2],
                0.001 * p.get("depth", 5),
                cut,
                cut and p.get("through", 1) == 1,
            )
            steps.append(step)
        return cls(steps)

    def encode(self, w, folder, s):
        first = self.steps[0]
        initial = bytearray(s[w.FEATURES])
        # Additional history atoms are stored before ResolvedFeatures in the
        # same archive. Shift only the known object and class references of
        # the unmodified, fingerprinted preamble, never scan user coordinates.
        shift = len(self.steps) - 1 + int(bool(self.post))
        check(len(initial) == 11560 and archive.uint(initial, 0) == 105)
        put32(initial, 0, 105 + shift)
        for at in (
            3496,
            3819,
            4062,
            4389,
            5141,
            6212,
            6342,
            6492,
            6504,
            6654,
            6666,
            6816,
            6828,
            7443,
            7498,
            7553,
            7608,
            7634,
            7970,
            8214,
            8347,
            8718,
            8864,
            8866,
            8880,
            8884,
            8886,
            8900,
            8904,
            8906,
            8920,
            8924,
            8926,
            8962,
            9002,
            9006,
            9008,
            9026,
            9030,
            9032,
            9046,
            9050,
            9052,
            9066,
            9070,
            9072,
            9086,
            9090,
            9092,
            9210,
            9218,
            9228,
            9232,
            9304,
            9380,
            9436,
            9452,
        ):
            put16(initial, at, archive.word(initial, at) + shift)
        base = prism.features(w, initial.copy(), first.bounds(w), first.rings, shift)
        _, stock = w.sample(folder, "drill")
        source = stock[w.FEATURES]
        check(len(source) == 27583 and source[26446:26453] == b"moICE_c")
        change = first.changes()
        anyedge = sum(len(poly) for poly in first.rings)
        inc = change + 4 * (anyedge - 4)
        put16(base, 4, 18 + 2 * len(self.steps))
        stream = bytearray(base)
        cursor = 251 + inc + shift
        feature = 198 + change + shift
        ice = None
        for i, step in enumerate(self.steps[1:], 1):
            chunk = prism.features(w, initial.copy(), step.bounds(w), step.rings, shift)
            # Following profiles use the already defined sketch, segment
            # and chain classes; only their instances are allocated.
            start = chunk.index(b"moExtrusion_c") - 6
            sk = chunk[6035:start]
            for key, slot in [(b"moSketchChain_c", 192 + change), (b"sgLineHandle", 179)]:
                at = sk.index(key)
                sk[at - 6 : at + len(key)] = tag(slot + shift)
            put32(sk, 28, step.sketch)
            put32(sk, 60, 569 + 2 * i)
            w.put(sk, len(sk) - 47, -step.z)
            sk[2:20] = text(step.sketch_name())
            stream += tag(175 + shift) + sk
            input_slot = cursor
            cursor += 19 + step.changes()
            if ice is None:
                ice = cursor
                stream += source[26440:26453]
                cursor += 1
            else:
                stream += tag(ice)
            feature = cursor
            record = source[26453:27441]
            # Object header, persistent feature number, input and operation.
            put32(record, 30, step.feature)
            put16(record, 50, input_slot)
            put32(record, 64, 570 + 2 * i)
            put32(record, 135, int(not step.cut))
            put16(record, 183, 58 + shift - i + int(not step.cut))
            put16(record, 191, 58 + shift - i + int(step.cut))
            put32(record, 199, 101 + i)
            for at in [890, 898]:
                put16(record, at, feature)
            w.put(record, 844, *step.bounds(w)[:3], step.bounds(w)[9] * 2)
            for at in [602, 742]:
                put32(record, at, step.feature)
                put32(record, at + 4, 1298483671 + i)
            put32(record, 499, 24)
            for at in (369, 389, 413, 433, 457, 630, 656, 770, 796):
                put32(record, at, 24)
                put32(record, at + 4, 1298483671)
            for at in (367, 387, 411, 431, 455, 600, 628, 654, 740, 768, 794):
                put16(record, at, 209 + change + shift)
            for at in (
                321,
                361,
                365,
                381,
                385,
                405,
                409,
                425,
                429,
                449,
                453,
                519,
                523,
                598,
                622,
                626,
                648,
                652,
                694,
                738,
                762,
                766,
                788,
                792,
                838,
                920,
            ):
                old = archive.word(record, at) - 0x8000
                put16(
                    record, at, 0x8000 + old - 4 + shift + (inc if old == 237 else change if old > 103 else 0)
                )
            if i == 1:
                solidclass = feature + 2
                surfaceclass = feature + 18
            record[734:736] = tag(surfaceclass)
            if i > 1:
                for key, slot in [
                    (b"moFromSktEnt3IntSurfIdRep_c", surfaceclass),
                    (b"moCompSolidBody_c", solidclass),
                ]:
                    at = record.index(key)
                    record[at - 6 : at + len(key)] = tag(slot)
            record[2:22] = text(step.feature_name())
            stream += record
            if step.through:
                end = source[27441:]
                end[0:2] = tag(236 + inc + shift)
                end[104:106] = tag(249 + inc + shift)
            else:
                end = chunk[-2040:]
                put32(end, 862, step.sketch + 1)
                for offset, slot in [
                    (1983, 249),
                    (1447, 247),
                    (794, 244),
                    (758, 242),
                    (625, 240),
                    (41, 238),
                    (0, 236),
                ]:
                    length = archive.word(end, offset + 4)
                    check(end[offset : offset + 2] == b"\xff\xff")
                    end[offset : offset + 6 + length] = tag(slot + inc + shift)
                put32(end, 12, int(step.depth < 0 if not step.cut else step.depth > 0))
            stream += end
            cursor += 36 + (0 if step.through else 6) - (0 if i == 1 else 2)
        if self.post:
            put16(stream,4,archive.word(stream,4)+1)
            stream += self.post.encode(w,folder,feature,cursor,change,inc,shift)
        s[w.FEATURES] = stream
        self.metadata(w, s)

    def metadata(self, w, s):
        xml = s[KEYWORDS]
        at = xml.index(b"<?xml")
        root = ET.fromstring(xml[at:])
        for step in self.steps[1:]:
            ET.SubElement(root, "Sketch", id=str(step.sketch), Name=step.sketch_name(), Dissectable="true")
            el = ET.SubElement(
                root,
                "Extrusion",
                id=str(step.feature),
                Name=step.feature_name(),
                DissectableChildren=str(step.sketch),
                Dissectable="true",
            )
            if not step.cut:
                el.set("Type", "Boss-Extrude")
        if self.post:
            self.post.xml(root)
        s[KEYWORDS] = (
            xml[:at] + b'<?xml version="1.0" encoding="UTF-8"?>\r\n' + ET.tostring(root, encoding="utf-8")
        )
        for k in ["Header2", w.CONFIG + "-ModelHeader"]:
            d = s[k]
            rows = bytearray()
            for i, step in enumerate(self.steps[1:], 1):
                for uid, name in [(step.sketch, step.sketch_name()), (step.feature, step.feature_name())]:
                    record = d[1628:1662]
                    put32(record, 12, 1298483671 + i)
                    rows += number(uid) + text(name) + record
            added=2*(len(self.steps)-1)
            if self.post:
                record=d[1628:1662]
                put32(record,12,1298483671+len(self.steps))
                rows+=number(self.post.feature)+text(self.post.title)+record
                added+=1
            put16(d,229,27+added)
            put16(d,2430,0x8000+73+2*added)
            d[1730:1730] = rows

        # History atoms are newest-first; the document history list follows
        # construction order. Both use the same persistent feature IDs.
        config = s[w.CONFIG]
        records=self.steps+([self.post] if self.post else [])
        extra = len(records) - 1
        check(len(config) == 25175 and archive.uint(config, 2828) == 1)
        for at in (21423, 22031, 22171, 22381, 22591, 22803, 23011, 23225, 23445, 23665, 24699, 24703):
            put16(config, at, archive.word(config, at) + extra)
        put32(config, 2824, 101 + extra)
        put32(config, 2828, len(records))
        entries = bytearray()
        for i in reversed(range(len(records))):
            atom = config[2846:2932]
            put32(atom, 34, 101 + i)
            put32(atom, 38, int(i < extra))
            for at in (42, 46):
                put32(atom, at, records[i].feature)
            if i < extra:
                entries += tag(57)
            entries += atom
        config[2846:2932] = entries
        mgr = s["Contents/CMgr"]
        check(archive.uint(mgr, 1989) == 1 and archive.uint(mgr, 1993) == 24)
        put32(mgr, 1989, len(records))
        mgr[1993:2005] = b"".join(number(op.feature) + mgr[1997:2005] for op in records)
        definition = s["Contents/Definition"]
        put32(definition, 0, records[-1].feature + 1)
        put32(definition, 8, records[-1].feature + 1)


@dataclass(frozen=True)
class Owner:
    key: tuple
    label: str


def boundaries(step):
    for ring in step.rings:
        yield from zip(ring, ring[1:] + ring[:1])


def inside(step, x, y):
    return (
        sum(
            1
            for (a, b), (c, d) in boundaries(step)
            if (b > y) != (d > y) and x < a + (c - a) * (y - b) / (d - b)
        )
        % 2
    )


def face_owners(program, topology):
    # In a Boolean sequence the surviving face can belong to any earlier
    # operation. Identify its generator by the surface and the finite span.
    owners = []
    for normal, loops, triangles in topology.faces:
        point = [math.fsum(topology.vertices[i][j] for i in triangles[0]) / 3 for j in range(3)]
        x, y, z = point
        for index in reversed(range(len(program.steps))):
            step = program.steps[index]
            stamp = 1298483671 + index
            feature = step.feature
            if abs(normal[2]) > 0.999999999:
                if step.through or not inside(step, x, y):
                    continue
                if abs(z - step.z - step.depth) < 1e-8:
                    end = 1
                elif abs(z - step.z) < 1e-8:
                    end = 0
                else:
                    continue
                if index:
                    owners.append(
                        Owner(
                            (81, feature, stamp, 0, end, 0, 0),
                            f"moEndFace3IntSurfIdRep_c,{feature},{end},0,0, \n",
                        )
                    )
                else:
                    owners.append(
                        Owner((40, feature, stamp, 0, end, 0), f"moEndFaceSurfIdRep_c,{feature},{end},0, \n")
                    )
                break
            if not step.through and not -1e-7 <= (z - step.z) / step.depth <= 1 + 1e-7:
                continue
            for edge, ((a, b), (c, d)) in enumerate(boundaries(step), 1):
                length = math.hypot(c - a, d - b)
                if length < 1e-10:
                    continue
                if abs((x - a) * (d - b) - (y - b) * (c - a)) > 1e-8 * length:
                    continue
                if (x - a) * (x - c) + (y - b) * (y - d) > 1e-13:
                    continue
                if index:
                    owners.append(
                        Owner(
                            (83, feature, stamp, 0, edge, -1, 0),
                            f"moFromSktEnt3IntSurfIdRep_c,{feature},{edge},-1,0, \n",
                        )
                    )
                else:
                    owners.append(
                        Owner((74, feature, stamp, 0, edge), f"moFromSktEntSurfIdRep_c,{feature},{edge}, \n")
                    )
                break
            else:
                continue
            break
        else:
            raise ValueError("无法把求解后的实体面对应到生成它的草图和特征。")
    return owners


def prepare(job, design):
    """Compile the history before dispatching standalone geometric encoders."""
    items = list(job["parts"])
    for index, group in enumerate(design.groups):
        item = items[index]
        ops = [op for op, _ in group]
        if (
            len(ops) < 2
            or item["kind"] not in ("box", "polyhedron")
            or item.get("faceted")
            or item.get("cylinders")
        ):
            continue
        if not all(op["kind"] in ("pad", "cut") and op.get("section") for op in ops):
            continue
        if ops[0]["kind"] != "pad" or any(
            op["kind"] == "pad" and not op["parameters"].get("merge") for op in ops[1:]
        ):
            continue
        if any(
            op["parameters"].get(k)
            for op in ops
            for k in ("startOffset", "limitPlane", "midplane", "secondDir", "subtract")
        ):
            continue
        try:
            low, high = ([x / 1000 for x in item[k]] for k in ("low", "high"))
            offset = (0.0, 0.0, 0.0)
            origin = offset
            if job["assembly"]:
                offset = ((low[0] + high[0]) / 2, (low[1] + high[1]) / 2, low[2])
                # Assembly translation belongs to the instance, not its sketch.
                xs, ys = zip(
                    *(q for op in ops if op["kind"] == "pad" for loop in op["section"]["rings"] for q in loop)
                )
                origin = (
                    (min(xs) + max(xs)) * 0.0005,
                    (min(ys) + max(ys)) * 0.0005,
                    ops[0]["section"]["height"] * 0.001,
                )
            program = Program.make(ops, origin)
            first = program.steps[0]
            check(abs(first.z) < 1e-8 and first.depth > 0, "首个拉伸需要从 XY 面正向生成。")
            check(all(abs(step.depth) > 1.0e-8 for step in program.steps))
            target = dict(item, program=program, offset=offset)
            if item["kind"] == "polyhedron":
                vertices, faces, _, _ = body.geometry(item, False)
                vertices = [body.sub(v, offset) for v in vertices]
                # The display and selection code use the last two entries for
                # the upper and lower end faces respectively.
                top = max(
                    (i for i, (n, _, _) in enumerate(faces) if n[2] > 0.999999),
                    key=lambda i: vertices[faces[i][1][0][0]][2],
                )
                bottom = min(
                    (i for i, (n, _, _) in enumerate(faces) if n[2] < -0.999999),
                    key=lambda i: vertices[faces[i][1][0][0]][2],
                )
                ordered = [f for i, f in enumerate(faces) if i not in (top, bottom)] + [
                    faces[top],
                    faces[bottom],
                ]
                target.update(kind="profile", mesh=(vertices, ordered))
            items[index] = target
        except ValueError:
            if design.strict:
                raise
    return dict(job, parts=items)


def write(w, folder, item, filename):
    doc, s = w.sample(folder, "box")
    offset = item["offset"]
    low, high = [[x / 1000 - t for x, t in zip(item[k], offset)] for k in ("low", "high")]
    box = w.bounds(low, high)
    w.model_bounds(s, box)
    w.ref_planes(s, "box", box)
    program = item["program"]
    if item["kind"] == "box":
        # The kernel elides the triangle array for a six-plane result.
        # Restore its oriented boundary, independent of the number of steps.
        vertices = [
            (x, y, z)
            for z in (low[2], high[2])
            for x, y in ((low[0], low[1]), (high[0], low[1]), (high[0], high[1]), (low[0], high[1]))
        ]
        triangles = []
        for a, b, c, d in [(i, (i + 1) % 4, 4 + (i + 1) % 4, i + 4) for i in range(4)] + [
            (4, 5, 6, 7),
            (3, 2, 1, 0),
        ]:
            triangles.extend(((a, b, c), (a, c, d)))
        faces = body.planar_faces(vertices, triangles)
        topology = body.Topology(vertices, faces)
    else:
        topology = body.Topology(*item["mesh"])
    owners = program.post.owners(program,topology) if program.post else face_owners(program,topology)
    item["endOwners"] = owners[-2:]
    s[w.BODY] = prism.solid(w, s[w.BODY], topology, owners)
    s[w.DISPLAY] = prism.display(w, s[w.DISPLAY], topology, box, owners)
    program.encode(w, folder, s)
    # Body manager entries name the last producing feature.
    oldname = text("Boss-Extrude1")
    title = text(program.post.title if program.post else program.steps[-1].feature_name())
    for key in (w.DISPLAY, w.MANAGER):
        s[key] = s[key].replace(oldname, title)
    w.part_name(s, filename)
    d = bytes(s[w.DISPLAY])
    mesh = w.mesh_from_tables(d, list(w.iter_tables(d)))
    w.thumbnail(s, [(mesh, (0.0, 0.0, 0.0))])
    data = archive.pack(doc, s)
    back = w.read_document_bytes(data).streams()
    check(back == s)
    view = w.read_saved_mesh(w.read_blocks(data))
    w.verify_mesh(view, box, "polyhedron", 0)
    return data, box, offset, view, d
