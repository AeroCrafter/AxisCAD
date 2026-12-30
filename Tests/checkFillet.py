"""Measure perpendicular sections of two STEP solids without using AxisCAD."""
from pathlib import Path
from math import hypot
import json
import sys

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part


def radius_at(shape, x, expected):
    plane = Part.makePlane(80, 80, App.Vector(x, -40, -40), App.Vector(1, 0, 0), App.Vector(0, 1, 0))
    section = plane.section(shape)
    curved = [edge for edge in section.Edges if edge.BoundBox.YLength > 0.01 and edge.BoundBox.ZLength > 0.01]
    assert len(curved) == 1, (x, len(curved))
    points = curved[0].discretize(Number=41)
    a, b, c = points[0], points[20], points[40]
    radius = (a-b).Length * (c-b).Length * (a-c).Length / (2 * (a-b).cross(c-b).Length)
    assert abs(radius-expected) < 0.002, (x, radius, expected)
    errors = [abs(hypot(p.y + 18 - expected, p.z - 16 + expected) - expected) for p in points]
    assert max(errors) < 0.002, (x, max(errors))
    return radius


def check(directory, name, stations, flipped):
    doc = json.loads((directory/(name+".axis")).read_text())
    assert doc['revision'] >= 15
    fillet = doc['features'][1]
    assert bool(fillet['p'].get('flipEnds', 0)) == flipped
    assert [(p["percent"], p["radius"]) for p in fillet["blendPoints"]] == stations[1:-1]
    shape = Part.read(str(directory/(name+".step")))
    assert len(shape.Solids) == 1 and shape.isValid() and shape.Solids[0].isClosed()
    bounds = shape.optimalBoundingBox(False)
    assert all(abs(a-b) < 0.002 for a,b in zip((bounds.XLength,bounds.YLength,bounds.ZLength), (100,36,16)))
    print(f"{name}   V={shape.Volume:.6f} mm³")
    for percent, expected in stations:
        x = (50-percent) if flipped else (percent-50)
        # A section on the end face is coincident. Move 1 µm into the solid.
        radius = radius_at(shape, min(49.999,max(-49.999,x)), expected)
        print(f"  {percent:3d}%   x={x:+3d} mm   requested R{expected}   measured R{radius:.6f} mm")
    return shape.Volume


def verify(directory):
    v0 = check(directory, "Grip", [(0,2),(24,5),(50,9),(76,6),(100,4)], False)
    v1 = check(directory, "GripReversed", [(0,2),(24,5),(56,8),(76,6),(100,4)], True)
    assert 56000 < v0 < v1 < 57600
    print("PASS two STEP solids, ten fillet stations and 410 section samples within 0.002 mm")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
