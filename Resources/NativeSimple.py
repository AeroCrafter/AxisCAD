"""Rebuild one editable basic extrusion from a native sketch and its solid.

Never infer dimensions from display triangles. The reconstructed sketch must
reproduce the complete, single solid in the original coordinate system.
"""

import math
import sys
from itertools import product
from xml.etree import ElementTree as ET

import NativeDepth as nd
from NativeDepth import check
from NativeFeatureReader import records
from SWProfile import analytic
from sldprt.blocks import find_block, read_blocks


def profile(row):
    plane = row.get("plane", [])
    check(len(plane) == 3 and all(nd.similar(a, b) for a, b in zip(plane, (
        (0, 0, 0), (1, 0, 0), (0, 1, 0)
    ))), "目前只支持在 XY 基准面上绘制的矩形、圆和同心圆。")
    segments = row.get("segments", [])
    guides = row.get("guides", [])
    check(not row.get("partial") and len(segments) == row["curves"] == len(guides))
    edges = [s for s, guide in zip(segments, guides) if not guide]
    if len(edges) == 4 and all(len(p) == 4 for p in edges):
        xs, ys = (sorted({p[i] for p in edges for i in (axis, axis + 2)}) for axis in (0, 1))
        check(len(xs) == len(ys) == 2)
        corners = list(product(xs, ys))
        # Both end points matter. A diagonal cannot stand in for a side.
        expected = {frozenset((a, b)) for a in corners for b in corners
                    if (a[0] == b[0]) != (a[1] == b[1])}
        check({frozenset((tuple(p[:2]), tuple(p[2:]))) for p in edges} == expected)
        return dict(kind="box", width=xs[1] - xs[0], height=ys[1] - ys[0],
                    x=sum(xs) / 2, y=sum(ys) / 2)
    check(1 <= len(edges) <= 2 and all(len(p) == 7 and p[:2] == p[2:4] and
          math.hypot(*p[4:6]) < 1.0e-8 for p in edges), "目前支持矩形、原点圆和原点同心圆。")
    diameters = sorted(2 * math.hypot(*p[:2]) for p in edges)
    check(min(diameters) > 0 and (len(edges) == 1 or diameters[1] > diameters[0]))
    return dict(kind="tube" if len(edges) == 2 else "cylinder", diameter=diameters[-1],
                bore=diameters[0] if len(edges) == 2 else 0)


def verify_geometry(data, spec):
    # Compare against the actual trimmed solid. Matching a volume or a bounding
    # box alone would also accept translated parts, blind holes and pockets.
    _, nodes, _, _ = analytic(data)
    check(sum(n.name == "FACE" for n in nodes) == {"box": 6, "cylinder": 3, "tube": 4}[spec["kind"]])
    sys.path.insert(0, str(nd.TOOLS / "sld2step"))
    from OCP.BRepAlgoAPI import BRepAlgoAPI_Common, BRepAlgoAPI_Cut
    from OCP.BRepGProp import BRepGProp
    from OCP.BRepPrimAPI import BRepPrimAPI_MakeBox, BRepPrimAPI_MakeCylinder
    from OCP.GProp import GProp_GProps
    from OCP.gp import gp_Pnt
    from sld2step import convert_bodies

    def volume(body):
        props = GProp_GProps()
        check(not body.IsNull())
        error = BRepGProp.VolumeProperties_s(body, props, 1.0e-11, True, False)
        check(0 <= error < 1.0e-8 and props.Mass() > 0)
        return props.Mass()

    shapes, report = convert_bodies(nodes)
    check(len(shapes) == len(report.bodies) == 1 and not report.errors)
    body = report.bodies[0]
    check(body["valid"] and body["solids"] == 1 and not body["face_errors"])
    d = spec["depth"]
    if spec["kind"] == "box":
        w, h = spec["width"], spec["height"]
        start = gp_Pnt(spec["x"] - w / 2, spec["y"] - h / 2, 0)
        rebuilt = BRepPrimAPI_MakeBox(start, w, h, d).Shape()
    else:
        rebuilt = BRepPrimAPI_MakeCylinder(spec["diameter"] / 2, d).Shape()
        if spec["bore"]:
            bore = BRepPrimAPI_MakeCylinder(spec["bore"] / 2, d).Shape()
            rebuilt = BRepAlgoAPI_Cut(rebuilt, bore).Shape()
    common = BRepAlgoAPI_Common(shapes[0], rebuilt)
    check(common.IsDone(), "无法核对重建体与原实体。")
    original, calculated, overlap = map(volume, (shapes[0], rebuilt, common.Shape()))
    check(all(math.isclose(original, v, rel_tol=1e-8, abs_tol=1e-9) for v in (calculated, overlap)),
          "原实体与草图拉伸不一致，已停止重建。")
    return original


def reconstruct(source, raw):
    check(source.suffix.casefold() == ".sldprt" and len(raw) <= 32 * 1024**2)
    blocks = read_blocks(raw)
    check(not find_block(blocks, "Contents/Config-1"), "多配置文件请保留原工程。")
    xml = ET.fromstring(nd.unpack(find_block(blocks, "swXmlContents/Features"), 2 * 1024**2))
    check(len(xml.findall("./{*}swModelList/{*}swModel")) == 1, "多配置文件请保留原工程。")
    tree = records([source], wires=True).get(str(source), [])
    check(tree, "本机没有可用的原始草图读取器。")
    sketches, bosses = ([item for item in tree if item["type"] == kind and item["state"] == "active"]
                        for kind in ("moProfileFeature_c", "moExtrusion_c"))
    check(len(sketches) == len(bosses) == 1, "请选择只有一张有效草图和一次基本拉伸的零件。")
    dims = [d for d in bosses[0]["dimensions"] if d["unit"] == "m" and d["name"] == "D1"]
    check(len(dims) == 1 and 0.00001 <= dims[0]["value"] <= 10)
    spec = profile(sketches[0])
    spec.update(depth=dims[0]["value"] * 1000, sketch=sketches[0]["name"], boss=bosses[0]["name"])
    data = nd.unpack(find_block(blocks, nd.BODY), 32 * 1024**2)
    spec["volume"] = verify_geometry(data, spec)
    check(source.read_bytes() == raw, "原件已更改，请重新打开。")
    return spec
