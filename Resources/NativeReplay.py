"""Decode original SW operations for an independent, checked native replay.

The caller rebuilds the proposed operations in order. This is never a fallback
mesh import. The original analytic solid is emitted only for verification.
"""
import json
import math
import subprocess
import sys

import NativeDepth as nd
import NativeFeatureReader as fr
from NativeDepth import check
from SWProfile import analytic
from sldprt.blocks import read_blocks, find_block


def document(source):
    reader = fr.reader()
    check(reader is not None, "缺少原生草图读取器。")
    out = subprocess.run([reader, "--json", source], capture_output=True, timeout=35)
    check(not out.returncode and len(out.stdout) < 36 * 1024 * 1024)
    doc = json.loads(out.stdout)
    check(doc["format"] == "swx_features" and doc["units"] == {"length": "m", "angle": "rad"})
    check(len(doc["files"]) == 1)
    file = doc["files"][0]
    check(len(file["configurations"]) == 1, "多配置源件保留原始树。")
    config = file["configurations"][0]
    check(config["index"] == 0 and config["name"] == file["active_configuration"])
    return config


def xyz(p, n=3, factor=1000):
    check(len(p) == n and all(math.isfinite(v) and abs(v * factor) < 1e6 for v in p))
    return [round(v * factor, 10) for v in p]


def uv(p):
    return xyz(p, 2)


def curves(sk):
    check(sk["kind"] == "plane" and 0 < len(sk["curves"]) <= 4096)
    frame = sk["placement"]
    x, y = (xyz(frame[k], factor=1) for k in ("x_axis", "y_axis"))
    check(max(abs(math.hypot(*q) - 1) for q in (x, y)) < 1e-7 and abs(dot(x, y)) < 1e-7)
    basis = xyz(frame["origin"]) + x + y
    edges, guides = [], []
    for i, c in enumerate(sk["curves"]):
        check(i == c["index"])
        kind = c["type"]
        if kind == "line" or kind == "arc":
            a, b = uv(c["start"]), uv(c["end"])
            check(math.dist(a, b) > 1e-6)
            row = a + b
            if kind == "arc":
                center = uv(c["center"])
                check(abs(math.dist(center, a) - math.dist(center, b)) < 1e-5)
                row += center + [int(c["clockwise"])]
        elif kind == "circle":
            center = uv(c["center"])
            r = c["radius"] * 1000
            check(0.0002 < r < 1e5)
            a = [center[0] + r, center[1]]
            row = a + a + center + [0]
        else:
            raise ValueError("保留未支持曲线的原始特征。")
        edges.append(row)
        guides.append(c["construction"])
    check(not all(guides))
    return basis, edges, guides


def constraint(row):
    kind = row["type"]
    refs = []
    for ref in row["references"]:
        if "curve" in ref:
            refs.append({"edge": ref["curve"]})
        elif "point" in ref:
            refs.append({"uv": uv(ref["point"])})
        else:
            return None
    if not 1 <= len(refs) <= 3:
        return None
    if "value" in row:
        if row.get("driven", True) or row.get("unit") not in ("m", "rad"):
            return None
        value = row["value"] * (1000 if row["unit"] == "m" else 180 / math.pi)
        check(math.isfinite(value))
        return dict(kind=kind, picks=refs, name=row["name"], value=value)
    return dict(kind=kind, picks=refs)


def sketch(item):
    sk = item["sketch"]
    basis, edges, guides = curves(sk)
    rules = sk.get("constraints") or {}
    links = []
    for rule in (rules.get("relations") or []) + (rules.get("dimensions") or []):
        try:
            parsed = constraint(rule)
            if parsed:
                links.append(parsed)
        except (KeyError, IndexError, TypeError, ArithmeticError, ValueError):
            continue
    return dict(kind="sketch", basis=basis, edges=edges, guides=guides, links=links)


def dot(a, b):
    return sum(x * y for x, y in zip(a, b, strict=True))


def plane_normal(basis):
    x, y = basis[3:6], basis[6:9]
    return [x[i - 2] * y[i - 1] - y[i - 2] * x[i - 1] for i in range(3)]


def surface(nodes, ref):
    """Analytic supports of a former edge may survive as multiple trimmed faces."""
    supports = []
    for i in ref.get("nodes") or []:
        check(nodes[i].name == "FACE")
        s = nodes[nodes[i].values["surface"]]
        v = s.values
        if s.name == "PLANE":
            direction = xyz(v["normal"], factor=1)
            supports.append([0] + xyz(v["pvec"]) + direction + [0])
        elif s.name == "CYLINDER":
            supports.append([1] + xyz(v["pvec"]) + xyz(v["axis"], factor=1) + [v["radius"] * 1000])
        else:
            raise ValueError("原边线所在的曲面需要保留。")
    check(supports and len(supports) < 65)
    return supports


def distance(item, key="D1"):
    values = [x["value"] * 1000 for x in item.get("dimensions", []) if x["name"] == key and x["unit"] == "m"]
    check(len(values) == 1 and 0.0001 < values[0] < 1e5)
    return values[0]


def extrude(item, sk, first, nodes):
    data = item["extrusion"]
    check(data["start"] == "sketch plane" and not data["cuts_outside"])
    end = data["end"]
    check(not data["second_end"] or end == "through all both")
    # moICE_c is shared by added and removed volumes. A label is only a
    # proposed direction. The native kernel accepts only the complete solid.
    kind = item["class"]
    hint = item["name"].casefold()
    cut = (kind == "moCut_c" or kind == "moICE_c" and not first and
           (end.startswith("through") or not hint.startswith(("凸台", "拉伸凸台", "boss", "extrude", "补上"))))
    check(not (first and cut))
    sign = -1 if cut != bool(data["reversed"]) else 1
    params = dict(solid=1, oneWay=1, through=0, merge=int(not first and not cut))
    if end in ("blind", "mid plane"):
        params["depth"] = sign * distance(item)
        if end == "mid plane":
            params["midplane"] = 1
    elif end in ("through all", "through all both") and cut:
        params.update(depth=sign, through=1, oneWay=int(end == "through all"))
    elif end in ("up to surface", "offset from surface"):
        # Only a planar, perpendicular stop is a constant-depth extrusion.
        basis = sk["basis"]
        n = plane_normal(basis)
        stops = surface(nodes, data["end_reference"])
        check(all(s[0] == 0 and abs(abs(dot(s[4:7], n)) - 1) < 1e-7 for s in stops))
        levels = [dot(s[1:4], n) - dot(basis[:3], n) for s in stops]
        check(max(levels) - min(levels) < 1e-6 and sign * levels[0] > 1e-6)
        depth = levels[0]
        if end == "offset from surface":
            depth -= sign * distance(item)
        check(sign * depth > 1e-6)
        params["depth"] = depth
    else:
        raise ValueError("未支持的拉伸终止条件。")
    return dict(kind="cut" if cut else "pad", params=params)


def turn(item, sk, first):
    data = item["revolution"]
    check(data["end"] == "blind" and not data["second_end"])
    angles = [math.degrees(v["value"]) for v in item["dimensions"] if v["unit"] == "rad"]
    check(len(angles) == 1 and abs(angles[0] - 360) < 0.0001)
    axes = []
    for row, guide in zip(sk["edges"], sk["guides"]):
        if not guide or len(row) != 4:
            continue
        x, y, a, b = row
        tilt = math.atan2(a - x, b - y) % math.pi
        if tilt > math.pi - 1e-8:
            tilt = 0
        pivot = x * math.cos(tilt) - y * math.sin(tilt)
        axes.append((abs(pivot), -math.dist([x, y], [a, b]), math.degrees(tilt), pivot))
    check(axes)
    _, _, angle, offset = min(axes)
    cut = item["class"] == "moRevCut_c"
    check(not (first and cut))
    return dict(kind="revolve", params=dict(angle=360, solid=1, axisAngle=angle, pivot=offset,
                merge=int(not first and not cut), subtract=int(cut), flipRev=int(data["reversed"])))


def treatment(item, nodes):
    references = item["replaced_edges"]
    check(not references["unreadable"] and 0 < len(references["edges"]) <= 256)
    edges = []
    for ref in references["edges"]:
        check(len(ref["faces"]) == 2)
        edges.append([surface(nodes, side) for side in ref["faces"]])
    fillet = item["class"] == "Fillet_c"
    if not fillet:
        angles = [v["value"] for v in item.get("dimensions", []) if v["unit"] == "rad"]
        check(not angles or len(angles) == 1 and abs(angles[0] - math.pi / 4) < 1e-7)
    check(len([v for v in item["dimensions"] if v["unit"] == "m"]) == 1)
    return dict(kind="fillet" if fillet else "chamfer",
                params=dict(r=distance(item), edges=0, edge=1), pairs=edges)


def operations(config, nodes):
    result, sketches, seen = [], {}, set()
    first = True
    for row in config["features"]:
        code, k = row["id"], row["class"]
        if k and ("Folder" in k or "Cabinet" in k or k == "moOriginProfileFeature_c" or
                  k == "moRefPlane_c" and code in (2, 3, 4)):
            continue
        check(not row["rolled_back"] and row["suppression"] == "active" and code not in seen)
        if k == "moProfileFeature_c":
            step = sketches[code] = sketch(row)
        elif k in ("moICE_c", "moExtrusion_c", "moCut_c", "moRevolution_c", "moRevCut_c"):
            refs = [s["id"] for s in row["sketches"] if s["role"] == "profile"]
            check(len(refs) == 1 and refs[0] in sketches)
            sk = sketches[refs[0]]
            if k in ("moRevolution_c", "moRevCut_c"):
                step = turn(row, sk, first)
            else:
                step = extrude(row, sk, first, nodes)
            step["profile"] = str(refs[0])
            first = False
        elif k in ("Fillet_c", "Chamfer_c") and not first:
            step = treatment(row, nodes)
        else:
            raise ValueError(f"保留原始操作 {k}")
        seen.add(code)
        result.append(dict(step, name=row["name"], number=str(code)))
    check(not first and 2 <= len(result) <= 160)
    return result


def proof(nodes, output):
    sys.path.insert(0, str(nd.TOOLS / "sld2step"))
    from sld2step import convert_bodies
    from OCP.BRepTools import BRepTools
    from OCP.BRepCheck import BRepCheck_Analyzer

    shapes, report = convert_bodies(nodes)
    check(len(shapes) == len(report.bodies) == 1 and not report.errors)
    info = report.bodies[0]
    check(info["valid"] and info["solids"] == 1 and not info["face_errors"])
    check(BRepCheck_Analyzer(shapes[0]).IsValid(), "无法核对原始实体。")
    check(not output.exists())
    check(BRepTools.Write_s(shapes[0], str(output)))


def plan(source, raw, output, config=None):
    from NativeImportCache import describe

    config = config or document(source)
    data = nd.unpack(find_block(read_blocks(raw), nd.BODY), 32 * 1024**2)
    nodes = analytic(data)[1]
    steps = operations(config, {n.index: n for n in nodes})
    rows = fr.records([source], wires=True)[str(source)]
    fields = describe(raw, rows, source=source).get("fields", [])
    check(fields, "原始树中没有可校验写回的尺寸。")
    proof(nodes, output)
    return dict(steps=steps, fields=fields, configuration=config["name"])
