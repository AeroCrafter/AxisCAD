"""Direct SP5 plane mates between picked horizontal extrusion caps.

Component identities belong to the document, while class and object
references are allocated in CArchive order. Renaming a component must
also update its operand path and the external feature reference.
"""

import math
import struct

from SWArchive2025 import check, uint, word


def selected(items, link):
    if link.get("type") != 0 or link.get("distance", 0) != 0:
        return None
    pair = []
    levels = []
    for face in (link["left"], link["right"]):
        index = face["index"]
        if type(index) != int or not 0 <= index < len(items):
            return None
        item = items[index]
        if (
            item["kind"] not in ("box", "plate")
            or face["radius"] != 0
            or not math.isclose(abs(face["axis"][2]), 1, abs_tol=1e-10)
        ):
            return None
        z = face["point"][2]
        height = (item["high"][2] - item["low"][2]) / 1000
        # The modeller reports the centre as the origin for general solids.
        local = z + (height / 2 if item["kind"] == "plate" else 0)
        if min(abs(local), abs(local - height)) > 1e-9:
            return None
        upper = local > height / 2
        levels.append(item["high" if upper else "low"][2])
        pair.append((index, upper))
    if pair[0][0] == pair[1][0] or not math.isclose(*levels, abs_tol=1e-7, rel_tol=0):
        return None
    return tuple(pair)


def u16(x):
    check(0 <= x <= 65535)
    return struct.pack("<H", x)


def u32(x):
    return struct.pack("<I", x)


def label(name):
    data = name.encode("utf-16le")
    check(len(data) < 510)
    return b"\xff\xfe\xff" + bytes([len(data) // 2]) + data


def name(i):
    return f"Coincident{i + 1}"


def first_id(n):
    return 29 + n - 2


def manager(w, data, pairs, n):
    if not pairs:
        return
    # moBCMate_c entries precede the part-node array. There is one new
    # class and one object per mate, so later class tags move as well.
    check(word(data, 593) == 0 and data[611:625] == b"moBCPartNode_c")
    rows = bytearray()
    for i, ((left, _), (right, _)) in enumerate(pairs):
        title = name(i)
        rows.extend(u16(0x8009) if i else b"\xff\xff\x01\x00\x0a\x00moBCMate_c")
        rows.extend(label("Default") + u32(0) + label(title) + u32(2) + u32(0) + label("moMateCoincident"))
        rows.extend(
            label(f"{title} (P{left + 1:05d}<1>,P{right + 1:05d}<1>)")
            + u32(0)
            + u32(first_id(n) + i)
            + u32(0)
        )
    for at in (951, 1243):
        data[at : at + 2] = u16(word(data, at) + len(pairs) + 1)
    data[593:595] = u16(len(pairs))
    # The caller still needs the original offsets for placement records.
    return rows


def logs(donor, pairs, n):
    for i in range(len(pairs)):
        # creation log and stamp
        yield donor["Header2"][1592:1626] + u32(first_id(n) + i) + label(name(i))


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


def archive_record(raw, seq, offset, slot):
    # Allocate objects in stream order. Each object gets a slot even
    # when its class was already declared by another component.
    edits = []
    ext = []
    for at in sorted((*DECLARATIONS, *TAGS)):
        if at in DECLARATIONS:
            cls = DECLARATIONS[at] + offset
            check(word(raw, at) == 65535)
            if seq:
                edits.append((at, 6 + word(raw, at + 4), u16(0x8000 + cls)))
            else:
                check(slot == cls)
                slot += 1
        else:
            cls = word(raw, at) - 0x8000
            check(0 < cls < slot)
            if cls > 13:
                edits.append((at, 2, u16(0x8000 + cls + offset)))
        if at in (2493, 3295):
            ext.append(slot)
        slot += 1
    if slot >= 32767:
        raise ValueError("配合记录超过 SP5 短引用表容量。")
    for obj, start in zip(ext, [2768, 3588]):
        for j in range(4):
            edits.append((start + 20 * j, 2, u16(obj)))
    return edits, slot


def build(w, doc, items, parts, pairs):
    n = len(items)
    extra = 4 * (n - 2)
    slot = 177 + extra
    data = bytearray(struct.pack("<IH", slot, len(pairs)))
    seed = doc[w.CONFIG + "-MatesList"]
    check(len(seed) == 3976 and uint(seed, 0) == 177 and word(seed, 4) == 1)
    for i, pair in enumerate(pairs):
        raw = seed[:]
        edits, slot = archive_record(raw, i, extra, slot)
        identity = first_id(n) + i
        edits.append((30, 26, label(name(i))))
        raw[64:68] = u32(identity)
        raw[219:221] = u16(1 if pair[0][1] == pair[1][1] else 2)
        for side, (index, upper) in enumerate(pair):
            item = items[index]
            part, box, move = parts[index][:3]
            x, y, z = move
            height = z + box[5 if upper else 8]
            direction = 1 if upper else -1
            label0 = f"P{index + 1:05d}"
            original = w.read_document_bytes(part).streams()
            stamp = uint(original["ModelStamps"], 4)
            # Feature 24 in these exact layouts is the rectangular boss.
            creation = uint(original["Header2"], 1656 if "holes" in item else 1640)
            end = int(upper ^ (item["kind"] == "plate" and "holes" not in item))
            face_id = 1 if end else 43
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
            edits.append(((372, 1353)[side], 64, label(f"moEndFaceSurfIdRep_c,24,{end},0, \n")))
            edits.append(((440, 1421)[side], (66, 60)[side], label(label0 + "-1@AxisSet")))
            # Link to the actual moExtFeature in the main configuration.
            at = (2299, 3150)[side]
            raw[at : at + 2] = u16(12 if index == 0 else 19 + 4 * (index - 1))
            path, stem = ((2514, 2626), (3299, 3475))[side]
            for at, value in ((path, label0 + ".SLDPRT"), (stem, label0)):
                edits.append((at, 4 + 2 * raw[at + 3], label(value)))
            at = (2719, 3566)[side]
            raw[at + 4 : at + 8] = u32(creation)
            raw[at + 8 : at + 12] = u32(end)
            for p in ([2770, 2790, 2810, 2830], [3590, 3610, 3630, 3650])[side]:
                raw[p + 4 : p + 8] = u32(creation)
            delta = 820 * side
            raw[2874 + delta : 2878 + delta] = u32(stamp)
            raw[2958 + delta : 2966 + delta] = struct.pack("<II", identity, 2 * i + side)
            w.put(raw, 2994 + delta, x + box[3], x + box[6], y + box[4], y + box[7])
            w.put(raw, 3026 + delta, x, y, height, 0.0, 0.0, float(direction))
            w.put(raw, 3091 + delta, -direction * height)
            w.put(raw, 3124 + delta, height)
        for at, length, repl in sorted(edits, reverse=True):
            raw[at : at + length] = repl
        data.extend(raw[6:])
    return data
