"""Recover editable plane profiles from the saved B-rep, without fitting a mesh."""

import json
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import NativeDepth as nd
from NativeDepth import check
from NativeGeometry import bodies, parse
from NativeFeatureReader import embedded_parts
from sldprt.blocks import find_block, read_blocks
from SWMotion import vector, scale, dot

LOCAL = "Config-0-FeatureBodies/LocalBodies"


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def unit(a):
    n = math.hypot(*a)
    check(math.isfinite(n) and n > 1e-10)
    return scale(a, 1 / n)


def frame(surface):
    normal = unit(surface["normal"])
    v = unit(cross(normal, surface["x_axis"]))
    u = unit(cross(v, normal))
    origin = surface["pvec"]
    check(all(math.isfinite(x) and abs(x) < 100 for x in origin))

    def project(p):
        d = vector(p, origin)
        check(abs(dot(normal, d)) < 1e-7)
        return [round(dot(axis, d) * 1000, 9) for axis in (u, v)]

    return normal, project, [*scale(origin, 1000), *u, *v]


def walk(lookup, first, link):
    seen = set()
    current = first
    while current:
        if current in seen:
            check(current == first)
            break
        check(len(seen) < 4096)
        seen.add(current)
        record = lookup[current].values
        yield record
        current = record[link]


def wire(lookup, loop, normal, project):
    chain = list(walk(lookup, loop["halfedge"], "forward"))
    check(chain)
    edges = []
    for index, h in enumerate(chain):
        edge = lookup[h["edge"]].values
        curve = lookup.get(edge["curve"])
        source = curve.name if curve else None
        if source == "CIRCLE":
            z = curve.values
            check(abs(abs(dot(normal, z["normal"])) - 1) < 1e-7)
            center = project(z["centre"])
            radius = z["radius"] * 1000
            check(0.0002 < radius < 100000)
            clockwise = (h["sense"] != z["sense"]) != (dot(normal, z["normal"]) < 0)
            if len(chain) == 1:
                a = [center[0] + radius, center[1]]
                return [[*a, *a, *center, 0]]

        def vertex(v):
            point = lookup[lookup[v["vertex"]].values["point"]].values
            return project(point["pvec"])

        a = vertex(chain[index - 1])
        b = vertex(h)
        check(math.dist(a, b) > 1e-6)
        if source == "CIRCLE":
            check(max(abs(math.dist(pt, center) - radius) for pt in (a, b)) < 1e-5)
            edges.append([*a, *b, *center, int(clockwise)])
        elif source == "LINE":
            check(abs(dot(normal, curve.values["direction"])) < 1e-7)
            edges.append([*a, *b])
        elif not source:
            # Some translations store the intersection as two planar p-curves.
            # Only two non-parallel planes guarantee a straight line.
            neighbour = lookup[h["other"]].values
            adjacent = lookup[lookup[neighbour["loop"]].values["face"]].values
            plane = lookup[adjacent["surface"]]
            check(plane.name == "PLANE" and abs(dot(normal, plane.values["normal"])) < 1 - 1e-8)
            edges.append([*a, *b])
        else:
            raise ValueError("曲线类型不支持")
    if all(len(e) == 7 and math.dist(e[4:6], edges[0][4:6]) < 1e-6 for e in edges):
        e = edges[0]
        return [[*e[:2], *e[:2], *e[4:6], 0]]
    return edges


def signed_area(edges):
    result = 0.0
    for e in edges:
        x, y, u, v = e[:4]
        result += x * v - y * u
        if len(e) == 7:
            cx, cy, rev = e[4:]
            rad = math.hypot(x - cx, y - cy)
            angle = (math.atan2(v - cy, u - cx) - math.atan2(y - cy, x - cx)) % (2 * math.pi)
            if x == u and y == v:
                angle = 2 * math.pi
            elif rev:
                angle -= 2 * math.pi
            result += rad * rad * (angle - math.sin(angle))
    return result / 2


def extrusion(nodes, lookup, normal, origin):
    # A planar end plus its exact translated counterpart with no intervening
    # axial steps. Do not invent thickness for a section of a complex part.
    height = set()
    for node in nodes:
        if node.name != "FACE":
            continue
        surf = lookup.get(node.values["surface"])
        if not surf:
            return None
        if surf.name == "CYLINDER":
            if abs(abs(dot(surf.values["axis"], normal)) - 1) > 1e-8:
                return None
        elif surf.name == "PLANE":
            alignment = abs(dot(surf.values["normal"], normal))
            if alignment < 1e-8:
                continue
            if abs(alignment - 1) > 1e-8:
                return None
            height.add(round(dot(normal, vector(surf.values["pvec"], origin)) * 1000, 7))
        else:
            return None
    if len(height) == 2 and 0.0 in height:
        return next(v for v in height if v != 0.0)


def faces(nodes, body):
    lookup = {n.index: n for n in nodes}
    lengths = {}
    for node in nodes:
        if node.name != "FACE":
            continue
        info = node.values
        surface = lookup.get(info["surface"])
        if not surface or surface.name != "PLANE":
            continue
        try:
            normal, project, basis = frame(surface.values)
            loops = []
            skipped = 0
            for loop in walk(lookup, info["loop"], "next"):
                try:
                    edges = wire(lookup, loop, normal, project)
                    area = abs(signed_area(edges))
                    check(1e-6 < area < 1e11 and len(edges) <= 1000)
                    loops.append((area, edges))
                except (KeyError, ValueError, IndexError, ArithmeticError):
                    skipped += 1
            if not loops:
                continue
            loops.sort(key=lambda x: -x[0])
            total = sum(len(x[1]) for x in loops)
            if total > 1600:
                continue
            diameter = [
                round(2 * math.dist(e[0][:2], e[0][4:6]), 7)
                for _, e in loops
                if len(e) == 1 and len(e[0]) == 7
            ]
            lines = [e for _, loop in loops for e in loop]
            check(all(math.isfinite(v) and abs(v) < 1e6 for e in lines for v in e))
            depth = None
            if not skipped:
                direction = tuple(round(c, 8) for c in normal) + (
                    round(dot(normal, surface.values["pvec"]), 9),
                )
                if direction not in lengths and len(lengths) < 64:
                    lengths[direction] = extrusion(nodes, lookup, normal, surface.values["pvec"])
                depth = lengths.get(direction)
            yield dict(
                depth=depth,
                number=info["node_id"],
                body=body,
                area=round(loops[0][0], 7),
                basis=basis,
                edges=lines,
                loops=len(loops),
                skipped=skipped,
                diameters=diameter,
            )
        except (KeyError, ValueError, IndexError, ArithmeticError):
            continue


def identify(raw):
    blocks = read_blocks(raw)
    data = nd.unpack(find_block(blocks, LOCAL), 64 * 1024**2)
    profiles = []
    count = 0
    seen = set()
    for i, (_, _, x) in enumerate(bodies(data)):
        check(i < 512)
        nodes = parse(x)
        count += sum(q.name == "BODY" for q in nodes)
        for record in faces(nodes, i + 1):
            key = (record["body"], record["number"])
            if key in seen:
                continue
            seen.add(key)
            profiles.append(record)
    check(profiles, "没有识别到能完整还原的平面轮廓。")
    profiles.sort(key=lambda q: (q["skipped"] > 0, -q["area"], -q["loops"]))
    return dict(bodies=count, found=len(profiles), profiles=profiles[:48])


def recognize(source, job):
    simple = job.get("simpleExtrusion") is True
    if simple:
        check(source.stat().st_size <= 32 * 1024**2, "该文件超出基本拉伸重建范围。")
    data = source.read_bytes()
    check(nd.digest(data) == job["sourceSHA"], "原文件已发生变化，请重开。")
    if simple:
        import NativeSimple

        try:
            return NativeSimple.reconstruct(source, data)
        except ImportError as exc:
            raise ValueError("重建基本拉伸需要本机的原生实体读取组件。") from exc
    if source.suffix.casefold() == ".sldasm":
        key = job["component"]
        check(Path(key).name == key and key.endswith(".sldprt") and "\\" not in key)
        ref = embedded_parts(data).get(key)
        if ref:
            data = nd.unpack(ref, 64 * 1024**2)
        else:
            matches = [
                x
                for x in source.parent.iterdir()
                if x.name.casefold() == key and not x.is_symlink() and x.is_file()
            ]
            check(len(matches) == 1 and matches[0].stat().st_size <= 64 * 1024**2)
            data = matches[0].read_bytes()
    return identify(data)


if __name__ == "__main__":
    try:
        print(
            json.dumps(
                recognize(Path(sys.argv[2]), json.load(sys.stdin)), ensure_ascii=False, allow_nan=False
            )
        )
    except Exception as e:
        sys.exit(str(e)[:180])
