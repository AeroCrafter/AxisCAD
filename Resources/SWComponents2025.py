"""SP5 component arrays for the fingerprinted two-instance tutorial assembly.

Every active occurrence has entries in the serialized assembly, configuration
manager, header, display list, document manager and tessellation directory.
The indices below apply only to the input verified in Native2025.sample.
"""

import copy
import struct
from xml.etree import ElementTree as ET

import SWCoincidence2025 as mates
from SWArchive2025 import check, pack, uint, word

CONFIG = "Contents/Config-0"
FEATURES = CONFIG + "-ResolvedFeatures"
MANAGER = "SwDocContentMgr/SwDocContentMgrInfo"
TREE = "swXmlContents/COMPINSTANCETREE"
DISPLAY = "Contents/DisplayLists"
DIR = "FaceTessellations/Directory"
VIS = "ThirdPtyStore/VisualStates"
CMGR = "Contents/CMgr"


def set16(data, at, value):
    # These SP5 layouts use the short form of CArchive object references.
    if value < 0 or value > 65535:
        raise ValueError("装配体超过此版支持的短引用表容量。")
    struct.pack_into("<H", data, at, value)


def set32(data, at, value):
    struct.pack_into("<I", data, at, value)


def identity(i):
    # Existing model features use IDs 20 through 28 in the seed header.
    return (18, 19)[i] if i < 2 else 29 + i - 2


def record(src, start, end, fields=(), words=()):
    d = src[start:end]
    for pos, value in fields:
        set32(d, pos - start, value)
    for pos, value in words:
        set16(d, pos - start, value)
    return d


def rename(w, raw, index, filename):
    source = "block20" if index == 0 else "cylinder20"
    w.text_records(raw, {source: f"P{index + 1:05d}", "assem20": "AxisSet"}, filename)
    return raw


def config(w, s, children, filename):
    data = s[CONFIG]
    n = len(children)
    check(word(data, 90) == 2 and word(data, 836) == 0x8008)
    check(data.index(b"moRelMgr_c") == uint(data, 18) + 58)
    set16(data, 90, n)
    rows = []
    for i, (box, move, created, stamp) in enumerate(children):
        if i == 0:
            row = record(data, 0, 836, [(400, stamp)])
            w.put(row, 280, *move)
            w.put(row, 314, *box)
        else:
            # moReference, moNodeName, moExtFeature and moCStringHandle
            # allocate four object slots for every additional occurrence.
            row = record(
                data,
                836,
                1354,
                [(876, identity(i)), (1258, identity(i)), (1133, stamp), (1185, 16 + i)],
                [(1127, 4 + i), (1292, 17 + 4 * (i - 1))],
            )
            w.put(row, 1013 - 836, *move)
            w.put(row, 1047 - 836, *box)
        rows.append(rename(w, row, i, filename))
    delta = 4 * (n - 2)
    for pos in (
        1651,
        4762,
        5708,
        6206,
        6712,
        7214,
        7728,
        8266,
        9224,
        22008,
        22329,
        22951,
        23091,
        23301,
        23511,
        23723,
        23931,
        24145,
        24365,
        24585,
        25027,
        25103,
    ):
        old = word(data, pos)
        check(old - 0x8000 in (25, 80, 87, 89))
        set16(data, pos, old + delta)
    features = s[FEATURES]
    set32(features, 0, uint(features, 0) + delta)
    for at in [4688, 4947]:
        set16(features, at, word(features, at) + delta)
    data = bytearray().join(rows) + data[1354:]
    set32(data, 18, data.index(b"moRelMgr_c") - 58)
    s[CONFIG] = data


def managers(w, s, children, filename, pairs):
    d = s[MANAGER]
    check(word(d, 311) == 3 and word(d, 951) == 0x8009)
    set16(d, 311, len(children) + 1)
    mate_rows = mates.manager(w, d, pairs, len(children))
    records = []
    for i, (_, offset, _, _) in enumerate(children):
        start, stop, pos = (0, 951, 850) if i == 0 else (951, 1267, 1190)
        row = record(d, start, stop, [(625 if i == 0 else 953, identity(i))])
        w.put(row, pos - start, *offset)
        if not i and pairs:
            row[595:595] = mate_rows
        records.append(rename(w, row, i, filename))
    s[MANAGER] = bytearray().join(records) + d[1267:]
    c = s[CMGR]
    check(uint(c, 1031) == 3 and word(c, 1904) == 0x800A)
    set32(c, 1031, len(children) + 1)
    rows = [rename(w, c[:1904], 0, filename)]
    for i in range(1, len(children)):
        rows.append(rename(w, record(c, 1904, 2290, [(2088, identity(i))]), i, filename))
    set16(c, 2372, word(c, 2372) + 8 * (len(children) - 2))
    s[CMGR] = bytearray().join(rows) + c[2290:]


def header(w, s, children, filename, pairs, donor):
    h = s["Header2"]
    n = len(children)
    check(word(h, 233) == 28 and word(h, 2261) == 2 and uint(h, 2234) == 29)
    set16(h, 233, 28 + n - 2 + len(pairs))
    set16(h, 2261, n)
    set32(h, 2234, 29 + n - 2 + len(pairs) + sum(m.kind == 5 for m in pairs))
    set32(h, 3082, n)
    extra = 3 * (n - 2) + 2 * len(pairs)
    for i in [2469, 2546, 2548, 2720, 2807, 2809, 2975]:
        set16(h, i, word(h, i) + extra)
    # Keep the original header's feature log and add a creation entry for
    # each new component. Each entry uses one log and two stamp objects.
    logs = [rename(w, h[:1546], 0, filename), rename(w, h[1546:1644], 1, filename)]
    refs = []
    for i, (_, _, created, _) in enumerate(children):
        if i > 1:
            logs.append(rename(w, record(h, 1546, 1644, [(1612, identity(i))]), i, filename))
        if i == 0:
            row = record(h, 2263, 2546, [(2492, created)])
        else:
            row = record(h, 2546, 2803, [(2749, created), (2779, i)])
        refs.append(rename(w, row, i, filename))
    logs.extend(mates.logs(donor, pairs, n))
    tail = rename(w, h[2803:], 1, filename)
    full = bytearray().join(logs) + h[1644:2263] + bytearray().join(refs) + tail
    s["Header2"] = full
    s[CONFIG + "-ModelHeader"] = full[:]


def display(w, s, children, filename):
    d = s[DISPLAY]
    n = len(children)
    check(word(d, 4465) == 3 and word(d, 8814) == 0x8038)
    set16(d, 4465, n + 1)
    rows = []
    for i, (box, move, created, stamp) in enumerate(children):
        if i == 0:
            start = 0
            row = record(d, 0, 8814, [(6053, created), (6049, stamp)])
            view, other = 5912, 7923
        else:
            start = 8814
            row = record(d, start, 11371, [(9248, identity(i)), (9002, created), (8998, stamp)])
            view, other = 8861, 10480
        w.put(row, view - start, *move)
        w.put(row, view + 33 - start, *box)
        w.put(row, other - start, *box)
        rows.append(rename(w, row, i, filename))
    s[DISPLAY] = bytearray().join(rows) + d[11371:]
    vis = s[VIS]
    check(uint(vis, 109) == 2 and word(vis, 776) == 0x8003)
    set32(vis, 109, n)
    base = vis[:776]
    w.text_records(base, {"cylinder": "P00002", "assem20": "AxisSet", "assem1": "AxisSet"}, filename)
    rows = [base]
    for i in [0, *range(2, n)]:
        row = record(vis, 776, 956, [(825, identity(i))])
        w.text_records(row, {"block": f"P{i + 1:05d}"})
        rows.append(row)
    for at in (1242, 1244):
        set16(vis, at, word(vis, at) + 6 * (n - 2))
    s[VIS] = bytearray().join(rows) + vis[956:]


def tree(w, s, children, overall, filename):
    root = ET.fromstring(s[TREE])
    ET.register_namespace("", root.tag.split("}")[0][1:])
    header = root.find("{*}swHeader")
    config = root.find(".//{*}swConfiguration")
    groups = root.find("{*}swModelList")
    owner = next(e for e in groups if e.get("id") == config.get("swModelRef"))
    main = next(e for e in header if e.get("id") == owner.get("swFileRef"))
    model = next(e for e in groups if e is not owner)
    child = next(e for e in header if e is not main)
    ref = owner.find("{*}swReference")
    main.set("swPath", filename)
    header[:] = [main]
    groups[:] = []
    owner[:] = []
    n = len(children)
    for i, (box, move, created, stamp) in enumerate(children):
        name = f"P{i + 1:05d}"
        f, m, r = map(copy.deepcopy, (child, model, ref))
        uid = 3 * i + 4
        f.attrib.update(id=str(uid + 2), swPath=name + ".SLDPRT", swCreationTime=str(created))
        m.attrib.update(
            id=str(uid + 1),
            swName=name,
            swFileRef=str(uid + 2),
            swBoundingBox=w.number_list(box[6:9] + box[3:6]),
            swLastModifiedStamp=str(stamp),
        )
        r.attrib.update(
            id=str(uid),
            swName=name,
            swComponentName=name,
            swID=str(identity(i)),
            swModelRef=str(uid + 1),
            swTransform="1 0 0 0 0 1 0 0 0 0 1 0 " + w.number_list(move) + " 1",
            swTransformStamp=str(102 if not i else 433),
        )
        header.append(f)
        groups.append(m)
        owner.append(r)
    owner.attrib.update(swName="AxisSet", swBoundingBox=w.number_list(overall[6:9] + overall[3:6]))
    groups.append(owner)
    config.set("swReference", "AxisSet")
    items = config.find("{*}swDisplayStateList")
    items.attrib.update(id=str(3 * n + 4), swCompNameList="".join(str(identity(i)) + "," for i in range(n)))
    items.find("{*}swDisplayState").attrib.update(id=str(3 * n + 5), swShowState="Yes," * n)
    for el in (header, groups):
        el.set("swObjCount", str(n + 1))
    root.set("swObjCount", str(3 * n + 5))
    s[TREE] = b'<?xml version="1.0" encoding="UTF-8"?>\r\n' + ET.tostring(root, encoding="utf-8")


def cache(w, s, parts, items, children, filename):
    table = s[DIR]
    entries = w.read_directory(bytes(table))
    key = "FaceTessellations/" + entries[0].chunk
    source = s[key]
    cut = source.index(struct.pack("<I", 1) + bytes.fromhex(entries[1].id))
    set32(table, 8, len(parts))
    rows = [table[:12]]
    for i, (_, _, _, stamp) in enumerate(children):
        if i == 0:
            row = record(table, 12, 128, [(54, stamp)])
        else:
            row = record(table, 128, len(table), [(128, i + 1), (176, stamp), (230, i)])
            struct.pack_into(
                "<Q", row, 196 - 128, int.from_bytes(bytes.fromhex(entries[1].id), "little") + i - 1
            )
        rows.append(rename(w, row, i, filename))
    s[DIR] = bytearray().join(rows)
    entries = w.read_directory(bytes(s[DIR]))
    check(len(entries) == len(parts))
    records = bytearray()
    for i, (e, part, item) in enumerate(zip(entries, parts, items)):
        end = cut if i == 0 else len(source)
        records.extend(
            w.face_record(
                e,
                source[end - 12 : end],
                part[4],
                part[1],
                item["inner"] / 1000,
                item["kind"] in ("polyhedron", "plate", "profile"),
            )
        )
    s[key] = records


def build(w, folder, items, parts, filename, pairs=()):
    doc, s = w.sample(folder, 2)
    children = []
    for raw, box, offset, mesh, display_data in parts:
        stats = w.read_document_bytes(raw).streams()["ModelStamps"]
        children.append((box, offset, uint(stats, 0), uint(stats, 4)))
    lo = [min(row) / 1000 for row in zip(*(i["low"] for i in items))]
    hi = [max(row) / 1000 for row in zip(*(i["high"] for i in items))]
    overall = w.bounds(lo, hi)
    w.model_bounds(s, overall)
    config(w, s, children, filename)
    donor = w.sample(folder, "contact")[1] if pairs else {}
    coax = None
    if any(p.kind==1 for p in pairs):
        from SWOperations2025 import coax_layout
        coax=w.read_document_bytes(coax_layout(folder/"op-coax.sldasm")).streams()[w.CONFIG+"-MatesList"]
    distance_source = (
        w.sample(folder, "distance")[1][CONFIG + "-MatesList"] if any(m.kind == 5 for m in pairs) else None
    )
    managers(w, s, children, filename, pairs)
    header(w, s, children, filename, pairs, donor)
    s[CONFIG + "-MatesList"] = (
        mates.build(w, donor, items, parts, pairs, distance_source,coax)
        if pairs
        else struct.pack("<IH", 177 + 4 * (len(parts) - 2), 0)
    )
    display(w, s, children, filename)
    tree(w, s, children, overall, filename)
    cache(w, s, parts, items, children, filename)
    w.thumbnail(s, [(p[3], p[2]) for p in parts])
    data = pack(doc, s)
    back = w.read_document_bytes(data).streams()
    check(back == s)
    check(word(back[CONFIG], 90) == len(children) and uint(back[CMGR], 1031) == len(children) + 1)
    check(
        word(back[MANAGER], back[MANAGER].index(b"moBCNode_c") - 8) == len(children) + 1
        and word(back[DISPLAY], 4465) == len(children) + 1
    )
    check(back["Header2"] == back[CONFIG + "-ModelHeader"])
    return data, back
