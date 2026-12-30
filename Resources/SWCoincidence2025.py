"""Direct SP5 plane mates between picked horizontal extrusion caps.

Component identities belong to the document, while class and object
references are allocated in CArchive order. Renaming a component must
also update its operand path and the external feature reference.
"""

import math
import struct
from dataclasses import dataclass

from SWArchive2025 import check, uint, word


@dataclass(frozen=True)
class PlaneMate:
    faces: tuple
    kind: int
    gap: float
    caption: str = ""

    @property
    def record(self):
        return {0: "moMateCoincident", 3: "moMateParallel", 5: "moMateDistanceDim_c"}[self.kind]

    def title(self, i):
        if self.caption:
            return self.caption
        return {0: "Coincident", 3: "Parallel", 5: "Distance"}[self.kind] + str(i + 1)


def selected(items, link):
    kind = link.get("type")
    gap = link.get("distance", 0)
    if kind not in (0, 3, 5) or not math.isfinite(gap) or (gap <= 0 if kind == 5 else gap != 0):
        return None
    pair = []
    levels = []
    for face in (link["left"], link["right"]):
        index = face["index"]
        if type(index) != int or not 0 <= index < len(items):
            return None
        item = items[index]
        if (
            item["kind"] not in ("box", "plate", "profile")
            or face["radius"] != 0
            or not math.isclose(abs(face["axis"][2]), 1, abs_tol=1e-10)
        ):
            return None
        z = face["point"][2]
        height = (item["high"][2] - item["low"][2]) / 1000
        # The modeller reports the centre as the origin for general solids.
        local = z + (height / 2 if item["kind"] in ("plate", "profile") else 0)
        if min(abs(local), abs(local - height)) > 1e-9:
            return None
        upper = local > height / 2
        levels.append(item["high" if upper else "low"][2])
        pair.append((index, upper))
    if pair[0][0] == pair[1][0]:
        return None
    if kind != 3 and not math.isclose(abs(levels[1] - levels[0]) / 1000, gap, abs_tol=1e-10, rel_tol=0):
        return None
    return PlaneMate(tuple(pair), kind, gap)


def u16(x):
    check(0 <= x <= 65535)
    return struct.pack("<H", x)


def u32(x):
    return struct.pack("<I", x)


def label(name):
    data = name.encode("utf-16le")
    check(len(data) < 510)
    return b"\xff\xfe\xff" + bytes([len(data) // 2]) + data


def identities(n, pairs):
    cursor = first_id(n)
    for mate in pairs:
        if mate.kind == 5:
            cursor += 1
        yield cursor
        cursor += 1


def first_id(n):
    return 29 + n - 2


def manager(w, data, pairs, n):
    if not pairs:
        return
    # moBCMate_c entries precede the part-node array. There is one new
    # class and one object per mate, so later class tags move as well.
    check(word(data, 593) == 0 and data[611:625] == b"moBCPartNode_c")
    rows = bytearray()
    for i, (mate, mid) in enumerate(zip(pairs, identities(n, pairs))):
        (left, _), (right, _) = mate.faces
        title = mate.title(i)
        rows.extend(u16(0x8009) if i else b"\xff\xff\x01\x00\x0a\x00moBCMate_c")
        rows.extend(label("Default") + u32(0) + label(title) + u32(2) + u32(mate.kind) + label(mate.record))
        rows.extend(label(f"{title} (P{left + 1:05d}<1>,P{right + 1:05d}<1>)") + u32(0) + u32(mid) + u32(0))
    for at in (951, 1243):
        data[at : at + 2] = u16(word(data, at) + len(pairs) + 1)
    data[593:595] = u16(len(pairs))
    # The caller still needs the original offsets for placement records.
    return rows


def logs(donor, pairs, n):
    for i, (mate, mid) in enumerate(zip(pairs, identities(n, pairs))):
        # creation log and stamp
        yield donor["Header2"][1592:1626] + u32(mid) + label(mate.title(i))


# Classes declared by the first record and referenced by subsequent records.
DECLARATIONS = {
    6: 177,
    232: 180,
    317: 184,
    869: 187,
    2201: 196,
    2219: 198,
    2245: 200,
    2271: 202,
    2398: 204,
    2453: 206,
    2481: 208,
    2493: 210,
    2735: 214,
}
TAGS = (
    28,
    250,
    252,
    568,
    1248,
    1250,
    1252,
    1317,
    1543,
    1844,
    2199,
    2512,
    2624,
    2766,
    2782,
    2786,
    2802,
    2806,
    2822,
    2826,
    3132,
    3134,
    3136,
    3140,
    3144,
    3249,
    3289,
    3293,
    3295,
    3297,
    3473,
    3582,
    3586,
    3602,
    3606,
    3622,
    3626,
    3642,
    3646,
)


class Archive:
    """The MFC archive interleaves class declarations and object slots.
    A new mate type or dimension changes all subsequent class references.
    """

    def __init__(self, extra):
        self.extra = extra
        self.slot = 177 + extra
        self.ids = {}

    def allocate(self, key, spelling):
        if key in self.ids:
            token = u16(0x8000 + self.ids[key])
        else:
            self.ids[key] = self.slot
            self.slot += 1
            token = b"\xff\xff\x01\x00" + u16(len(spelling)) + spelling
        self.slot += 1
        if self.slot >= 32767:
            raise ValueError("配合记录超过 SP5 短引用表容量。")
        return token

    def reference(self, key):
        if key >= 177:
            check(key in self.ids)
            return self.allocate(key, b"")
        self.slot += 1
        return u16(0x8000 + key + (self.extra if key > 13 else 0))

    def record(self, raw, mate, sides):
        edits = []
        ext = []
        for at in sorted((*DECLARATIONS, *TAGS)):
            # One ID reference per actual generating line. Each one
            # allocates slots before the following operand is serialized.
            if 2766 <= at < 2842 or 3582 <= at < 3662:
                if at in (2766, 3582):
                    side = int(at == 3582)
                    records = bytearray()
                    n, later = sides[side]
                    for arc in range(n, 0, -1):
                        if side or arc != n:
                            if later:
                                records += self.allocate("side", b"moFromSktEnt3IntSurfIdRep_c") + u16(0)
                            else:
                                records += self.allocate(214, b"moFromSktEntSurfIdRep_c") + u16(0)
                        records += self.reference(208) + u16(ext[side])
                        pos = 3590 if side else 2770
                        records += raw[pos : pos + 8] + u32(arc)
                        if later:
                            records += u32(0xFFFFFFFF) + u32(0)
                    edits.append((at, 80 if side else 76, records))
                continue
            if at in (2453, 3289, 2735):
                # A subsequent extrusion uses a different face identifier
                # and a three-integer segment reference. Either operand can
                # be the first occurrence of its class in the archive.
                later = sides[int(at == 3289)][1]
                if at == 2735:
                    key, spelling = ("side", b"moFromSktEnt3IntSurfIdRep_c") if later else (214, b"moFromSktEntSurfIdRep_c")
                else:
                    key, spelling = ("cap", b"moEndFace3IntSurfIdRep_c") if later else (206, b"moEndFaceSurfIdRep_c")
                length = 2 if at == 3289 else 6 + word(raw, at + 4)
                edits.append((at, length, self.allocate(key, spelling)))
                continue
            if at in DECLARATIONS:
                check(word(raw, at) == 65535)
                end = at + 6 + word(raw, at + 4)
                key = mate.record if at == 6 else DECLARATIONS[at]
                spelling = mate.record.encode("ascii") if at == 6 else raw[at + 6 : end]
                edits.append((at, end - at, self.allocate(key, spelling)))
            else:
                edits.append((at, 2, self.reference(word(raw, at) - 0x8000)))
            if at in (2493, 3295):
                ext.append(self.slot - 1)
        return edits

    def distance(self, w, donor, mid, gap, points):
        # The dimension follows both operands. Its numeric parameter, witness
        # lines, cached linear extent and endpoints all use metres.
        check(donor[3789:3811] == b"moDisplayDistanceDim_c" and donor[4563:4571] == label("D1"))
        row = donor[3783:5665]
        edits = []
        for at in (3783, 4367, 4500, 4536, 4561, 5189):
            pos = at - 3783
            if at == 4561:
                edits.append((pos, 2, self.reference(6)))
            else:
                check(word(row, pos) == 65535)
                length = 6 + word(row, pos + 4)
                typ = bytes(row[pos + 6 : pos + length])
                edits.append((pos, length, self.allocate(typ, typ)))
        row[4604 - 3783 : 4608 - 3783] = u32(mid - 1)
        x, y, z = points[0]
        other = points[1][2]
        w.put(row, 4625 - 3783, x, y, z, x, y, other)
        w.put(row, 4822 - 3783, z, -x, y)
        for at in (4593, 5153, 5177):
            w.put(row, at - 3783, gap)
        for at in (4983, 5007):
            w.put(row, at - 3783, z - other)
        for pos, length, data in reversed(edits):
            row[pos : pos + length] = data
        return row


def build(w, doc, items, parts, pairs, distance_source=None):
    n = len(items)
    extra = 4 * (n - 2)
    archive = Archive(extra)
    data = bytearray(struct.pack("<IH", archive.slot, len(pairs)))
    seed = doc[w.CONFIG + "-MatesList"]
    check(len(seed) == 3976 and uint(seed, 0) == 177 and word(seed, 4) == 1)
    for i, (mate, identity) in enumerate(zip(pairs, identities(n, pairs))):
        pair = mate.faces
        points = []
        raw = seed[:]
        edits = []
        sides = []
        if mate.kind == 3:
            raw[167] = 4
        edits.append((30, 26, label(mate.title(i))))
        raw[64:68] = u32(identity)
        raw[219:221] = u16(1 if pair[0][1] == pair[1][1] else 2)
        for side, (index, upper) in enumerate(pair):
            item = items[index]
            part, box, move = parts[index][:3]
            x, y, z = move
            height = z + box[5 if upper else 8]
            direction = 1 if upper else -1
            points.append((x, y, height))
            label0 = f"P{index + 1:05d}"
            original = w.read_document_bytes(part).streams()
            stamp = uint(original["ModelStamps"], 4)
            feature = 24
            edge_count = sum(map(len, item["contours"])) if "contours" in item else 4
            creation = uint(original["Header2"], 1656 if "holes" in item else 1640)
            end = int(upper ^ (item["kind"] == "plate" and "holes" not in item))
            face_id = 1 if end else 43
            title = f"moEndFaceSurfIdRep_c,24,{end},0, \n"
            if "endOwners" in item:
                owner = item["endOwners"][0 if upper else 1]
                _, feature, creation, _, end = owner.key[:5]
                title = owner.label
                step = next(step for step in item["program"].steps if step.feature == feature)
                edge_count = sum(map(len, step.rings))
            sides.append((edge_count, feature != 24))
            frame = (515, 1490)[side]
            for at in (frame, 2881 + 820 * side, 2917 + 820 * side):
                w.put(raw, at, x, y, z)
            for at in ((897, 1138), (1846, 2087))[side]:
                w.put(raw, at, x, y, height)
                w.put(raw, at + 40, float(direction))
            for at in ((301, 340), (1301, 1321))[side]:
                raw[at : at + 4] = u32(face_id)
            for at in ((297, 360, 2321, 2325), (1297, 1341, 3172, 3176))[side]:
                raw[at : at + 4] = u32(101 if end else 102)
            edits.append(((372, 1353)[side], 64, label(title)))
            edits.append(((440, 1421)[side], (66, 60)[side], label(label0 + "-1@AxisSet")))
            # Link to the actual moExtFeature in the main configuration.
            at = (2299, 3150)[side]
            raw[at : at + 2] = u16(12 if index == 0 else 19 + 4 * (index - 1))
            path, stem = ((2514, 2626), (3299, 3475))[side]
            for at, value in ((path, label0 + ".SLDPRT"), (stem, label0)):
                edits.append((at, 4 + 2 * raw[at + 3], label(value)))
            at = (2719, 3566)[side]
            edits.append((at, 16, u32(feature) + u32(creation) + u32(end) + u32(0) + (u32(0) if feature != 24 else b"")))
            pos = 3590 if side else 2770
            raw[pos : pos + 8] = u32(feature) + u32(creation)
            delta = 820 * side
            raw[2874 + delta : 2878 + delta] = u32(stamp)
            raw[2958 + delta : 2966 + delta] = struct.pack("<II", identity, 2 * i + side)
            w.put(raw, 2994 + delta, x + box[3], x + box[6], y + box[4], y + box[7])
            w.put(raw, 3026 + delta, x, y, height, 0.0, 0.0, float(direction))
            w.put(raw, 3091 + delta, -direction * height)
            w.put(raw, 3124 + delta, height)
        edits.extend(archive.record(raw, mate, sides))
        for at, length, repl in sorted(edits, reverse=True):
            raw[at : at + length] = repl
        data.extend(raw[6:])
        if mate.kind == 5:
            data.extend(archive.distance(w, distance_source, identity, mate.gap, points))
    return data
