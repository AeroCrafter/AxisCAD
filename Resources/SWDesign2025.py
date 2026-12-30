"""Bind authored operations to native feature IDs before publishing a document.

The input is the active operation graph, separate from optional project storage.
A face count or matching mass cannot establish the identity of a source feature.
The record writer works on actual IDs, not global substitutions in a binary file.
"""

import math
import re
import struct
import subprocess
import tempfile
import unicodedata
from dataclasses import dataclass, replace
from functools import lru_cache
from pathlib import Path
from xml.etree import ElementTree as ET

import SWArchive2025 as archive

KEYWORDS = "swXmlContents/KeyWords"
HEADER = "Header2"
MFC = b"\xff\xfe\xff"


def check(ok, reason="原生特征记录与设计步骤不一致。"):
    if not ok:
        raise ValueError(reason)


def text(value):
    raw = value.encode("utf-16le")
    check(0 < len(raw) < 510, "特征名称过长。")
    return MFC + bytes([len(raw) // 2]) + raw


def unique(candidate, used):
    value = unicodedata.normalize("NFC", candidate).strip()
    check(bool(value) and len(value.encode("utf-16le")) <= 416, "请缩短特征名称后再保存。")
    value = re.sub(r"[\x00-\x1f\x7f]", " ", value).translate(
        str.maketrans('@<>:/\\?*"|', "＠＜＞：／＼？＊＂｜")
    )
    current = value
    i = 1
    while current.casefold() in used:
        i += 1
        current = value + " (" + str(i) + ")"
    used.add(current.casefold())
    return current


def index_graph(graph, depth=0):
    check(depth <= 4 and graph.get("version") == 1, "不支持此设计记录版本。")
    keys = graph["bodies"]
    check(keys and len(keys) == len(set(keys)) and all(isinstance(k, str) and k for k in keys))
    nodes = graph["nodes"]
    index = {}
    for node in nodes:
        key = node["id"]
        check(isinstance(key, str) and key and key not in index, "设计特征编号重复。")
        for link in ("sketch", "support", "plane"):
            if node.get(link) and not node.get("suppressed"):
                check(node[link] in index, f"{node['name']} 缺少前序引用。")
        index[key] = node
    # A visible instance can originate in a hidden component. Take a snapshot
    # at the copy step; later modifications of the parent must not leak in.
    required = set(keys)
    if graph.get("assembly"):
        for node in reversed(nodes):
            if node["id"] in required and node["kind"] == "move" and node.get("parameters", {}).get("copy"):
                required.add(node["target"])
    groups = {k: [] for k in required}
    mates = []
    issues = []
    if graph.get("equations"):
        issues.append("设计方程式")
    if graph.get("rolledBack"):
        issues.append("回退栏后的特征")
    sketches = {}
    consumed = set()
    for op in nodes:
        key = op["id"]
        kind = op["kind"]
        target = op.get("target", "")
        title = op["name"]
        if op.get("suppressed"):
            if graph.get("complete") or target in groups:
                issues.append(title + "（压缩）")
            continue
        if kind == "mate":
            if graph.get("complete") or target in keys or op.get("other") in keys:
                mates.append(op)
            continue
        if kind == "sketch":
            sketches[key] = op
            continue
        owner = key if key in groups else target
        if owner not in groups:
            if graph.get("complete"):
                issues.append(title)
            continue
        if kind == "import" and op.get("component"):
            child, internal, missing = index_graph(op["component"], depth + 1)
            if len(child) == 1 and not internal:
                groups[owner].extend(next(iter(child.values())))
                issues.extend(missing)
                continue
        if kind=="loft" and op.get("profiles"):
            ids=op["profiles"]
            if any(x not in sketches or x in consumed for x in ids):
                issues.append(title+"（放样草图引用）")
            else:
                consumed.update(ids)
                op=dict(op,titles=[sketches[x]["name"] for x in ids])
                if any(sketches[x].get("networkRules") for x in ids):
                    issues.append(title+"（放样截面约束）")
        source = op.get("sketch")
        sketch = sketches.get(source)
        if source:
            if not sketch or source in consumed:
                issues.append(title + "（草图引用）")
            consumed.add(source)
        if kind == "move" and graph.get("assembly"):
            if op.get("parameters", {}).get("copy", 0):
                check(key != target and groups.get(target), title + " 的源组件缺失。")
                groups[key] = groups[target].copy()
            continue
        groups[owner].append((op, sketch))
    if graph.get("complete"):
        issues.extend(op["name"] + "（独立草图）" for k, op in sketches.items() if k not in consumed)
    return {k: groups[k] for k in keys}, mates, issues


@dataclass(frozen=True)
class Plan:
    groups: list
    mates: list
    keys: list
    strict: bool

    @classmethod
    def compile(cls, job):
        graph = job.get("design")
        if not graph or job.get("targetVersion", 2025) != 2025:
            return None
        check(len(graph["bodies"]) == len(job["parts"]))
        strict = bool(job.get("strict"))
        groups, mates, missing = index_graph(graph)
        if strict:
            if bool(graph.get("assembly", job["assembly"])) != job["assembly"]:
                raise ValueError("设计记录和导出文档类型不一致。")
            for group in groups.values():
                for op, sketch in group:
                    if op["kind"] not in ("pad", "hole", "cut","loft","revolve","linear","radial") and not (op["kind"]=="fillet" and group[0][0].get("section")):
                        missing.append(op["name"])
                    for source in (op, sketch):
                        if not source:
                            continue
                        p = source.get("parameters", {})
                        if source.get("plane") or source.get("support") or p.get("limitPlane"):
                            missing.append(source["name"] + "（外部基准）")
                        if source.get("networkRules") or any(
                            r["type"] not in (1, 2) for r in source.get("relations", [])
                        ):
                            missing.append(source["name"] + "（草图约束）")
            if missing:
                raise ValueError(
                    "无法逐项写入 " + "、".join(dict.fromkeys(missing))[:160] + "。已停止保存，原件未改动。"
                )
        check(len(mates) == job.get("mateCount", 0), "配合数量与活动特征树不符。")
        return cls(list(groups.values()), mates, graph["bodies"], strict)

    def connections(self, pairs):
        if not pairs and not self.strict:
            return pairs
        check(len(pairs) == len(self.mates), "配合无法一一对应。")
        named = []
        used = set()
        for mate, source in zip(pairs, self.mates):
            left, right = (self.keys[i] for i, _ in mate.faces)
            check(
                (left, right) == (source.get("target"), source.get("other")),
                source["name"] + " 的配合引用不一致。",
            )
            p = source.get("parameters", {})
            mode = p.get("mode", 0)
            gap = abs(p.get("gap", 0)) * 0.001 if mode == 0 else 0.0
            kind = 3 if mode == 1 else 2 if mode==2 else 1 if mate.radii else 5 if gap > 1e-10 else 0
            check(
                mate.kind == kind and math.isclose(mate.gap, gap, abs_tol=1e-10),
                source["name"] + " 的配合尺寸不一致。",
            )
            named.append(replace(mate, caption=unique(source["name"], used)))
        return named

    def publish(self, w, files, labels, model, folder, pairs, items):
        from SWOperations2025 import verify_generated
        if self.strict:
            check(len(labels) == len(self.groups))
        expected = {}
        for name, ops,item in zip(labels, self.groups,items):
            if item.get("generated"):
                verify_generated(w,files[name],item)
                continue
            post=getattr(item.get("program"),"post",None)
            if post:ops=ops[:-1]
            try:
                files[name], expected[name] = bind(w, files[name], ops, folder)
                if post:verify_generated(w,files[name],item)
            except ValueError:
                if self.strict:
                    raise
        if self.strict:
            verify_features(files, expected)
        if pairs:
            streams = w.read_document_bytes(files[model]).streams()
            m = streams[w.CONFIG + "-MatesList"]
            check(archive.word(m, 4) == len(pairs))
            cursor = 6
            for i, mate in enumerate(pairs):
                label = text(mate.title(i))
                at = m.index(label, cursor)
                for k in [HEADER, w.MANAGER, w.CONFIG + "-ModelHeader"]:
                    check(label in streams[k], "配合名回读不一致。")
                cursor = at + len(label)
                if mate.kind == 5:
                    dim = m.index(text("D1"), cursor)
                    check(
                        math.isclose(w.doubles(m, dim + 30, 1)[0], mate.gap, abs_tol=1e-10),
                        "配合尺寸回读不一致。",
                    )


@dataclass
class Slot:
    key: int
    original: str
    node: object
    offset: int
    name: str = ""


def catalog(w, streams):
    xml = streams[KEYWORDS]
    start = xml.index(b"<?xml")
    root = ET.fromstring(xml[start:])
    f = streams[w.FEATURES]
    slots = []
    for node in root.iter():
        if node.tag not in ("Sketch", "Extrusion") or node.get("Type") == "Origin":
            continue
        k = int(node.get("id"))
        label = node.get("Name")
        if not label or k <= 0:
            continue
        token = text(label)
        candidates = [
            m.start()
            for m in re.finditer(re.escape(token), f)
            if m.end() + 12 <= len(f) and archive.uint(f, m.end() + 8) == k
        ]
        check(len(candidates) == 1, "无法识别活动特征 " + label)
        slots.append(Slot(k, label, node, candidates[0]))
    return root, xml[:start], sorted(slots, key=lambda x: x.offset)


def retitle(data, changes):
    # Resolve all spans before editing. Handles swapped names, UTF-16
    # surrogate pairs, different byte counts and repeated historical labels.
    edits = []
    for old, new, offset in changes:
        before = text(old)
        if old == new:
            continue
        starts = [offset] if offset is not None else [m.start() for m in re.finditer(re.escape(before), data)]
        for start in starts:
            check(data[start : start + len(before)] == before)
            edits.append((start, start + len(before), text(new)))
    result = bytearray(data)
    end = len(result)
    for a, b, repl in sorted(edits, reverse=True):
        check(b <= end)
        result[a:b] = repl
        end = a
    return bytes(result)


def dimension_values(w, f, slot, end):
    # The last record for a sketch dimension holds the solved value.
    values = {}
    # A user may name a feature "D1". The slot label is never a dimension.
    start = slot.offset + len(text(slot.original))
    # A following edge feature or pattern has its own parameters. Its D1
    # must not overwrite the preceding boss depth or make a through cut blind.
    for name in (b"Fillet_c",b"moLPattern_c",b"moCirPattern_c"):
        at=f.find(struct.pack("<HHH",65535,1,len(name))+name,start,end)
        if at>=0:end=at
    for m in re.finditer(rb"\xff\xfe\xff([\x02-\x07])D\x00", f[start:end]):
        at = start + m.start() + 4
        stop = at + 2 * m[1][0]
        if stop + 30 > end:
            continue
        name = f[at:stop].decode("utf-16le", "ignore")
        if not re.fullmatch(r"D[1-9][0-9]*", name):
            continue
        val = w.doubles(f, stop + 22, 1)[0]
        check(math.isfinite(val))
        values[name] = val
    return values


def native_index(w, streams):
    root, lead, slots = catalog(w, streams)
    f = streams[w.FEATURES]
    dims = [
        dimension_values(w, f, s, next_slot.offset if next_slot else len(f))
        for s, next_slot in zip(slots, slots[1:] + [None])
    ]
    return root, lead, slots, dims


def bind(w, data, operations, folder):
    doc = w.read_document_bytes(data)
    streams = doc.streams()
    root, lead, slots, dims = native_index(w, streams)
    label = "、".join(op["name"] for op, _ in operations)[:144] or "未匹配的零部件"
    check(
        operations and len(slots) == 2 * len(operations),
        label + " 与实际原生步骤数量不同，无法保留原特征树。",
    )
    used = {
        el.get("Name", "").casefold()
        for el in root
        if el.tag not in ("Sketch", "Extrusion") or el.get("Type") == "Origin"
    }
    changes = []
    for i, (op, source_sketch) in enumerate(operations):
        sketch, feature = slots[i * 2 : i * 2 + 2]
        check(sketch.node.tag == "Sketch" and feature.node.tag == "Extrusion", "草图与特征顺序不一致。")
        p = op.get("parameters", {})
        active = dims[i * 2 + 1]
        if op["kind"] == "pad":
            check(
                feature.node.get("Type") == "Boss-Extrude" and "D1" in active and (not i or op.get("section")),
                op["name"] + " 未匹配到独立的拉伸记录。",
            )
            check(
                not any(p.get(k) for k in ("depth2", "startOffset", "subtract", "midPlane")),
                op["name"] + " 的拉伸条件不能保留。",
            )
            if "depth" in p:
                check(
                    math.isclose(abs(p["depth"]), abs(active["D1"]) * 1000, abs_tol=1.0e-6),
                    op["name"] + " 的拉伸深度与原始操作不符。",
                )
        elif op["kind"] in ("hole", "cut"):
            check(
                i > 0
                and feature.node.get("Type") != "Boss-Extrude"
                and b"moICE_c" in streams[w.FEATURES],
                "未匹配到独立的切除。",
            )
            if op["kind"] == "cut" and op.get("section") and not p.get("through", 1):
                check("D1" in active and math.isclose(abs(p.get("depth", 5)), abs(active["D1"]) * 1000, abs_tol=1e-6), op["name"]+" 的切除深度与源设计不一致。")
            else:
                check(not active and p.get("through", 1) == 1, op["name"] + " 的终止条件不能保留。")
            if op["kind"] == "hole":
                drive = list(dims[i * 2].values())
                count = op.get("positionCount", 0) if p.get("positions") else 4 if p.get("four") else 1
                check(
                    len(drive) == count > 0
                    and all(math.isclose(1000 * x, p.get("d", 0), abs_tol=1e-6) for x in drive),
                    op["name"] + " 的驱动孔径没有完整写入。",
                )
        else:
            raise ValueError(op["name"] + " 缺少对应的原生操作。")
        sketch.name = unique(source_sketch["name"] if source_sketch else sketch.original, used)
        feature.name = unique(op["name"], used)
        for slot in (sketch, feature):
            slot.node.set("Name", slot.name)
            changes.append((slot.original, slot.name, None))
    # The native model is in metres but the keyword search cache is in
    # document units. Read the unit factor from the intact local sample.
    if any(dims):
        factor = units(w, folder, root)
        for slot, values in zip(slots, dims):
            for el in list(slot.node):
                if el.tag == "Dimension":
                    slot.node.remove(el)
            for k, val in values.items():
                entry = ET.SubElement(slot.node, "Dimension", {"Name": k})
                entry.text = ("<MOD-DIAM>" if slot.node.tag == "Sketch" else "") + format(
                    val / factor, ".12g"
                )
    streams[KEYWORDS] = (
        lead + b'<?xml version="1.0" encoding="UTF-8"?>\r\n' + ET.tostring(root, encoding="utf-8") + b"\r\n"
    )
    streams[w.FEATURES] = retitle(streams[w.FEATURES], [(s.original, s.name, s.offset) for s in slots])
    for k in (HEADER, w.CONFIG + "-ModelHeader"):
        header = streams[k]
        edits = []
        for slot in slots:
            token = struct.pack("<I", slot.key) + text(slot.original)
            check(header.count(token) == 1, "特征头记录不唯一。")
            edits.append((slot.original, slot.name, header.index(token) + 4))
        streams[k] = retitle(header, edits)
    for k in (w.DISPLAY, w.MANAGER):
        streams[k] = retitle(streams[k], changes)
    result = archive.pack(doc, streams)
    after = w.read_document_bytes(result).streams()
    _, _, back, solved = native_index(w, after)
    check([(s.key, s.name) for s in slots] == [(s.key, s.original) for s in back] and dims == solved)
    check(streams[w.BODY] == after[w.BODY])
    return result, [(str(slot.key), slot.name, slot.node.tag, values) for slot, values in zip(slots, dims)]


def verify_features(files, expected):
    # Read the independent native feature graph without AxisCAD's optional
    # history, including the actual profile links, before publishing any file.
    from NativeFeatureReader import reader

    exe = reader()
    if not exe:
        return
    with tempfile.TemporaryDirectory() as root:
        names = list(expected)
        for start in range(0, len(names), 24):
            paths = {}
            for i, name in enumerate(names[start : start + 24]):
                path = Path(root) / f"p{i}.SLDPRT"
                path.write_bytes(files[name])
                paths[str(path)] = expected[name]
            try:
                run = subprocess.run(
                    [exe, "--dimensions", "--sketches", *paths], capture_output=True, check=True, timeout=40
                )
            except (OSError, subprocess.SubprocessError) as exc:
                raise ValueError("原生特征回读失败。") from exc
            sections = {}
            current = None
            for line in run.stdout.decode("utf-8").splitlines():
                row = line.split("\t")
                if row[0] == "file":
                    current = sections.setdefault(row[1], [])
                elif current is not None:
                    current.append(row)
            for path, rows in paths.items():
                verify_rows(sections.get(path, []), rows)


def verify_rows(rows, expected):
    features = []
    parents = {}
    dimensions = {}
    classes = {"moProfileFeature_c", "moExtrusion_c", "moICE_c", "moBaseBody_c"}
    for row in rows:
        if len(row) < 2:
            continue
        tag, key = row[:2]
        if tag == "feature" and len(row) >= 5 and row[3] in classes:
            features.append((key, row[2], row[3], row[4]))
        elif tag == "uses sketch" and row[3:4] == ["profile"]:
            parents.setdefault(key, []).append(row[2])
        elif tag == "dimension" and len(row) >= 5 and row[4] == "m":
            dimensions[key, row[2]] = float(row[3])
        elif tag == "sketch dimension" and len(row) >= 8 and row[3] == "driving" and row[7] == "m":
            dimensions[key, row[5]] = float(row[6])
    check(len(features) == len(expected), "原生特征数量回读不一致。")
    for i, (key, name, tag, values) in enumerate(expected):
        kind = "moProfileFeature_c" if tag == "Sketch" else "moExtrusion_c" if i == 1 else "moICE_c"
        check(features[i] == (key, name, kind, "active"), name + " 的原生特征状态或编号不符。")
        if tag == "Extrusion":
            check(parents.get(key) == [expected[i - 1][0]], name + " 的原生草图引用不符。")
        for dim, value in values.items():
            check(
                math.isclose(dimensions.get((key, dim), math.nan), value, abs_tol=1e-10),
                name + " 的 " + dim + " 驱动尺寸不符。",
            )


def units(w, folder, root):
    # Only consult local, fingerprinted layouts. Never accept paths from a document.
    return _units(w, str(folder), root.get("id"))


@lru_cache(maxsize=32)
def _units(w, folder, identifier):
    for typ, (name, _) in w.SAMPLES.items():
        if not name.lower().endswith(".sldprt") or not (Path(folder) / name).is_file():
            continue
        try:
            _, s = w.sample(Path(folder), typ)
        except (OSError, ValueError):
            # Other layouts may be absent or obsolete. Only a verified
            # sample matching this model's stamp can supply its units.
            continue
        if str(archive.uint(s["ModelStamps"], 0)) != identifier:
            continue
        _, _, slots, dims = native_index(w, s)
        for slot, values in zip(slots, dims):
            if slot.node.tag != "Extrusion" or not values:
                continue
            old = slot.node.find("Dimension")
            if old is None:
                continue
            val = float(old.text)
            for scale in (0.001, 0.0254, 1.0):
                if math.isclose(val * scale, values[old.get("Name")], rel_tol=1e-6):
                    return scale
    raise ValueError("无法确认原生标注单位。")
