"""Generate a local display directly from a saved analytic part without tessellation."""

import json
import math
import sys
from types import SimpleNamespace

import NativeBodyEdit as body
import NativeDepth as nd
from NativeGeometry import parse
from NativeRecognition import LOCAL
from sldprt.blocks import read_blocks, find_block


def triangles(partitions):
    sys.path.insert(0, str(nd.TOOLS / "sld2step"))
    from OCP.BRep import BRep_Tool
    from OCP.BRepMesh import BRepMesh_IncrementalMesh
    from OCP.TopExp import TopExp_Explorer
    from OCP.TopAbs import TopAbs_FACE, TopAbs_REVERSED
    from OCP.TopoDS import TopoDS
    from OCP.TopLoc import TopLoc_Location
    from sld2step import convert_bodies

    vertices = []
    indices = []
    for _, _, transmit in partitions:
        nodes = parse(transmit)
        shapes, report = convert_bodies(nodes)
        nd.check(len(shapes) == sum(n.name == "BODY" for n in nodes) and not report.errors)
        for shape, info in zip(shapes, report.bodies, strict=True):
            nd.check(info["valid"] and not info["face_errors"], "内嵌件中有不能验证的曲面。")
            tess = BRepMesh_IncrementalMesh(shape, 0.018, False, 0.24, False)
            nd.check(tess.IsDone(), "实体离散化失败。")
            faces = TopExp_Explorer(shape, TopAbs_FACE)
            points = {}
            while faces.More():
                face = TopoDS.Face_s(faces.Current())
                location = TopLoc_Location()
                mesh = BRep_Tool.Triangulation_s(face, location)
                nd.check(mesh and mesh.NbTriangles() > 0)
                transform = location.Transformation()
                ids = [None]
                for i in range(1, mesh.NbNodes() + 1):
                    xyz = tuple(mesh.Node(i).Transformed(transform).Coord())
                    nd.check(all(math.isfinite(v) and abs(v) < 1e6 for v in xyz))
                    key = tuple(round(v, 8) for v in xyz)
                    if key not in points:
                        points[key] = len(vertices)
                        vertices.append(xyz)
                    ids.append(points[key])
                flip = face.Orientation() == TopAbs_REVERSED
                for i in range(1, mesh.NbTriangles() + 1):
                    a, b, c = [ids[j] for j in mesh.Triangle(i).Get()]
                    if len({a, b, c}) == 3:
                        indices.append((a, c, b) if flip else (a, b, c))
                nd.check(len(indices) < 4000000, "内嵌件的显示面片过多。")
                faces.Next()
    nd.check(indices)
    return SimpleNamespace(vertices=vertices, triangles=indices)


def inspect(source, raw, folder, relay):
    # The source may have a preview but no display. Only render a true
    # imported part with no further model features in its active partition.
    import NativeFeatureReader

    history = NativeFeatureReader.records([source]).get(str(source), [])
    nd.check(
        history
        and any(r["type"] == "moMBimport_c" for r in history)
        and not any(r.get("curves") for r in history),
        "无法核对本机导入实体。",
    )
    blocks = read_blocks(raw)
    data = nd.unpack(find_block(blocks, LOCAL), 64 * 1024**2)
    mesh = triangles(body.local_bodies(data))
    packed = relay["packed"](mesh)
    folder.mkdir(exist_ok=True)
    (folder / "0.mesh").write_bytes(packed)
    result = dict(
        sourceSHA256=nd.digest(raw),
        items=[
            dict(
                label=source.stem,
                hidden=False,
                vertices=len(mesh.vertices),
                triangles=len(mesh.triangles),
                sha256=nd.digest(packed),
                transform=[],
            )
        ],
        warnings=[],
        records=relay["inspect_records"](source),
        suppressed=0,
        unplaced=0,
        missing=[],
    )
    for k, empty in (("properties", {}), ("configurations", [])):
        try:
            result[k] = relay["read_" + k](source)
        except (RuntimeError, ValueError, KeyError):
            result[k] = empty
    nd.check(nd.digest(source.read_bytes()) == result["sourceSHA256"])
    (folder / "result.json").write_text(json.dumps(result, ensure_ascii=False))
