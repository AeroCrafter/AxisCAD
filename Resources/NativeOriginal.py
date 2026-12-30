"""Bind existing sketch dimensions to the actual producing operation and faces.

The native face history contains Parasolid entity indices. The body, shell,
surface and both rim curves are checked before edits. This is independent of
the display triangle order and of the language used for the feature name.
"""

import math
import struct
import subprocess
from collections import defaultdict
from dataclasses import dataclass, field, replace

import NativeBodyEdit as body
import NativeBores as bores
import NativeDepth as nd
import NativeFeatureReader as fr
import NativeGeometry as geom
import NativeRadial as radial
from NativeDepth import check, near, similar, read_blocks, find_block


@dataclass
class Source:
    index: int
    name: str
    faces: dict
    sketches: dict
    extrusions: dict
    midpoints: set = field(default_factory=set)

    def owner(self, sketch):
        uses = self.sketches.get(sketch, set())
        check(len(uses) == 1, "草图有多个使用方。")
        return next(iter(uses))


def provenance(path):
    exe = fr.reader()
    check(exe)
    try:
        out = subprocess.run(
            [exe, "--dimensions", "--sketches", "--faces", path], capture_output=True, timeout=32
        )
    except subprocess.TimeoutExpired as error:
        raise RuntimeError("核对实体面的特征来源超时。") from error
    check(out.returncode == 0 and len(out.stdout) < 32 * 1024**2)
    results = []
    current = None
    for line in out.stdout.decode("utf8", "replace").splitlines():
        cols = line.split("\t")
        if len(cols) < 3:
            continue
        tag, key, value = cols[:3]
        if tag == "configuration":
            current = Source(int(key), value, defaultdict(set), defaultdict(set), {})
            results.append(current)
        elif current is not None:
            if tag == "uses sketch" and len(cols) > 3 and cols[3] == "profile":
                current.sketches[value].add(key)
            elif (
                tag == "relation" and value == "at middle" and len(cols) > 3 and cols[3].endswith(", curve 0")
            ):
                current.midpoints.add(key)
            elif tag == "extrusion":
                current.extrusions[key] = value
            elif tag == "face" and value.strip() and value.split()[0].isdigit():
                current.faces[int(key)].add(value.split()[0])
    check(results, "文件没有可核对的配置。")
    return [q for q in results if q.faces or q.sketches or q.extrusions]


def payload(raw, index=0):
    blocks = read_blocks(raw)
    source = "Contents/Config-" + str(index)
    result = {}
    for k in (nd.BODY, nd.FEATURES, nd.CONFIG, nd.LW, nd.DISPLAY):
        key = k.replace(nd.CONFIG, source)
        result[k] = nd.unpack(find_block(blocks, key), 32 * 1024**2)
    check(sum(len(data) for data in result.values()) <= 72 * 1024**2)
    return result


def shell_of(index, lookup):
    face = lookup[index]
    check(face.name == "FACE")
    shell = lookup[face.values["shell"]]
    region = lookup[shell.values["region"]]
    solid = lookup[region.values["body"]]
    check(solid.name == "BODY" and solid.values["body_type"] == 1)
    return solid.index


@dataclass
class Owned:
    cut: bores.Cut
    bodies: frozenset
    feature: str
    faces: frozenset


def circles(s, history, source):
    x = geom.transmit(s[nd.BODY], 0)
    nodes = geom.parse(x)
    lookup = {q.index: q for q in nodes}
    env = nd.doubles(s[nd.LW], 4, 10)
    f = s[nd.FEATURES]
    tables = list(nd.iter_tables(s[nd.DISPLAY]))
    boxes = [nd.doubles(s[nd.DISPLAY], t.end + 12, 10) for t in tables]
    check(boxes and len(boxes) < 20000)
    features = {q["number"]: q for q in history if q["config"] == source.name}
    check(features)
    by_pos = {}
    walls = defaultdict(list)
    uses = defaultdict(set)
    for item in nodes:
        if item.name != "FACE":
            continue
        surf = lookup.get(item.values["surface"])
        if not surf or surf.name != "CYLINDER":
            continue
        uses[surf.index].add(item.index)
        for feature in source.faces.get(item.index, ()):
            walls[feature].append((item.index, surf.values["radius"]))
    available = defaultdict(list)
    for h, r, face in radial.bands(x, nodes, boxes, env, by_face=True):
        by_pos[h.offsets] = face
        for creator in source.faces.get(face, ()):
            available[creator].append((h, r))
    for sk in features.values():
        if not sk.get("circles") or not sk.get("plane") or sk["state"] != "active":
            continue
        try:
            use = source.owner(sk["number"])
            ft = features[use]
            check(ft["state"] != "suppressed" and ft["type"] in ("moExtrusion_c", "moICE_c", "moCut_c"))
            check(available[use])
            start = bores.feature_start(f, sk)
            end = bores.feature_start(f, ft)
            check(start < end < start + 320000)
        except (ValueError, KeyError, IndexError):
            continue
        for d in sk["dimensions"]:
            if d.get("role") != "driving" or d.get("kind") != "diameter" or not d.get("reference"):
                continue
            try:
                radius = d["value"] / 2
                expected = {face for face, r in walls[use] if near(r, radius)}
                check(expected and len(expected) <= 32)
                at, anchor = bores.driver(f, start, end, d)
                through = source.extrusions.get(use) in ("through all", "through all both")
                group = radial.circle_group(f, sk, d, start, at, available[use], [], through=through)
                touched = frozenset(by_pos[h.offsets] for h in group)
                # Every same-radius cylindrical face produced by this feature
                # must be accounted for, including all instances of equal circles.
                check(touched == expected and len(touched) == len(group))
                check(all(uses[lookup[i].values["surface"]] <= touched for i in touched))
                # Write shared cylinder radii just once, but update the
                # different circles on both ends of every trimmed wall.
                seen = set()
                for hole in group:
                    if through and not hole.outer and not hole.blind:
                        original = next(t for t, b in zip(tables, boxes) if hole.fits(b, radius))
                        surface = bores.surface_id(s[nd.DISPLAY], original)
                        if surface and surface.split(",")[1] == use:
                            hole.surface = surface
                    indices = hole.offsets
                    hole.offsets = tuple(i for i in indices if i not in seen)
                    check(len(hole.offsets) >= 2)
                    seen.update(indices)
                bodies = frozenset(shell_of(i, lookup) for i in touched)
                label = "台阶直径" if group[0].outer else "孔径"
                if len(group) > 1:
                    label += f" × {len(group)}"
                param = bores.field("N" + sk["number"] + d["name"], sk, d["name"], label, 2e3 * radius)
                cut = bores.Cut(param, group, at, anchor, radius, d["value"])
                yield Owned(cut, bodies, use, touched)
            except (ValueError, KeyError, IndexError, StopIteration, OverflowError, struct.error):
                continue


def candidates(s, history, source, *, verify=True):
    records = list(circles(s, history, source))
    check(records)
    if verify:
        selected = set().union(*(z.bodies for z in records))
        try:
            body.solid(s[nd.BODY], multiple=True, selected=selected)
        except (ValueError, IndexError, KeyError, RuntimeError):
            if len(selected) == 1:
                raise
            good = set()
            for group in sorted(selected):
                try:
                    body.solid(s[nd.BODY], multiple=True, selected={group})
                    good.add(group)
                except (ValueError, IndexError, KeyError, RuntimeError):
                    continue
            records = [q for q in records if q.bodies <= good]
    check(records, "没有独立的圆柱特征可修改。")
    result = {e.cut.param["key"]: e for e in records}
    check(len(result) == len(records))
    return result


def extra_controls(s, history, source):
    if any(q["type"] == "moMBimport_c" for q in history) and len(s[nd.BODY]) < 2048:
        import NativeFreeSketch

        try:
            return NativeFreeSketch.edit(s, history, source)
        except ValueError:
            pass

    if history[-1]["type"] == "Fillet_c" and history[-1]["state"]=="active":
        import NativeRelief

        try:
            return NativeRelief.edit(s, history, source)
        except ValueError:
            pass

    if any(q["type"] == "moShell_c" and q["state"] == "active" for q in history):
        import NativeShell

        return [NativeShell.layout(s, history, source)]
    if history[-1]["type"] == "moICE_c" and any(q["type"] == "moMBimport_c" for q in history):
        import NativeOptics

        try:
            return [NativeOptics.describe(s, history, source)]
        except ValueError:
            pass
    import NativeChamfer

    try:
        options, _ = NativeChamfer.inspect(s, history, source)
    except ValueError:
        import NativeTurn

        return [c.param for c in NativeTurn.descriptor(s, history, source).cuts]
    return [q[0] for q in options.values()]


def controls(path, raw, history):
    sources = provenance(path)
    if sources and (len(sources) > 1 or sources[0].index != 0):
        import NativeShank

        shank, _ = NativeShank.find(raw, history, sources)
        return dict(sha=nd.digest(raw), mm=0, fields=[shank.field])
    check(len(sources) == 1 and sources[0].index == 0)
    s = payload(raw)
    try:
        options = candidates(s, history, sources[0])
        fields = [x.cut.param for x in options.values()]
    except ValueError:
        from NativeEndFace import options as end_options
        import NativeMidpoint

        try:
            active = end_options(s, history, sources[0])
            fields = [op.param for op in active.values()]
            for op in active.values():
                if op.midpoint:
                    fields.insert(0, NativeMidpoint.control(op, history))
        except ValueError:
            fields = extra_controls(s, history, sources[0])
    return dict(sha=nd.digest(raw), mm=0, fields=fields)


def change(path, raw, fields, history):
    check(
        fields
        and all(type(v) in (int, float) and math.isfinite(v) and 0.001 <= v < 1000 for v in fields.values())
    )
    sources = provenance(path)
    if all(key.startswith("ES") for key in fields):
        import NativeShank

        return NativeShank.change(raw, history, sources, fields)
    check(len(sources) == 1 and sources[0].index == 0)
    s = payload(raw)
    if all(k.startswith("EQ") for k in fields):
        import NativeFreeSketch

        return NativeFreeSketch.change(s, raw, fields, history, sources[0])
    if all(k.startswith("EF") for k in fields):
        import NativeRelief

        return NativeRelief.change(s, raw, fields, history, sources[0])
    if all(k.startswith("EV") for k in fields):
        import NativeOptics

        return NativeOptics.change(s, raw, fields, history, sources[0])
    if all(k.startswith("EH") for k in fields):
        import NativeShell

        return NativeShell.change(s, raw, fields, history, sources[0])
    if all(k.startswith("ER") for k in fields):
        import NativeTurn

        return NativeTurn.change(s, raw, fields, history, sources[0])
    if all(k.startswith("EA") for k in fields):
        import NativeChamfer

        return NativeChamfer.change(s, raw, fields, history, sources[0])
    if all(k.startswith("E") for k in fields):
        import NativeEndFace

        available = NativeEndFace.options(s, history, sources[0])
        if any(op.midpoint for op in available.values()):
            return NativeEndFace.cross_edit(raw, s, available, fields, history, sources[0])
        check(set(fields) <= available.keys())
        active = tuple(
            op for key, op in available.items() if key in fields and abs(fields[key] - op.param["mm"]) > 1e-8
        )
        check(active, "深度未改变。")
        return NativeEndFace.alter(raw, s, active, fields, history)
    options = candidates(s, history, sources[0], verify=False)
    check(set(fields) <= options.keys())
    edits = [z for k, z in options.items() if k in fields and abs(fields[k] - z.cut.param["mm"]) > 1e-8]
    check(edits, "尺寸没有变化。")
    sig = bores.signature([nd.doubles(s[nd.DISPLAY], t.end + 12, 10) for t in nd.iter_tables(s[nd.DISPLAY])])
    before = bores.Perforated([z.cut for z in edits], nd.doubles(s[nd.LW], 4, 10), sig)
    after = replace(before, cuts=[replace(c, radius=fields[c.param["key"]] / 2000) for c in before.cuts])
    selected = set().union(*(z.bodies for z in edits))
    check(len(set().union(*(z.faces for z in edits))) == sum(len(z.faces) for z in edits))
    buffer = bytearray(geom.transmit(s[nd.BODY], 0))
    f, volume, area = bores.revise(s, buffer, before, after)
    block = body.encode(s[nd.BODY], buffer)
    props = body.compare(
        s[nd.BODY], block, volume, area * 1e-6, multiple=True, precise=True, selected=selected
    )
    data = nd.rewrite(
        raw,
        {
            nd.FEATURES: f,
            nd.BODY: block,
            nd.CONFIG: body.mass_delta(s[nd.CONFIG], [props]),
            nd.DISPLAY: bores.reshape(s[nd.DISPLAY], before, after),
        },
    )
    for a, b in zip(before.cuts, after.cuts, strict=True):
        sk = next(q for q in history if q["number"] == a.param["feature"])
        d = next(q for q in sk["dimensions"] if q["name"] == a.param["name"] and q.get("role") == "driving")
        d["value"] = b.radius * 2
        sk["circles"] = [
            (i, x, y, b.radius if near(r, a.radius) and any(similar((x, y), h.uv) for h in a.holes) else r)
            for i, x, y, r in sk["circles"]
        ]
    return before, after, data, history
