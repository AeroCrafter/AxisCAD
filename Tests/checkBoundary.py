"""Read neutral STEP geometry without AxisCAD and compare it with the design."""
import json
import sys
from math import pi, hypot, atan2, degrees
from pathlib import Path

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part

root = Path(sys.argv[1])


def read(name, height):
    doc = json.loads((root / (name + ".axis")).read_text())
    part = Part.read(str(root / (name + ".step")))
    assert part.isValid() and len(part.Solids) == 1 and part.Solids[0].isClosed()
    assert abs(part.BoundBox.ZLength - height) < 0.0001, (name, part.BoundBox)
    assert abs(part.BoundBox.ZMin) < 0.0001
    assert doc["revision"] == 22 and len(doc["features"]) == 3
    sketch = doc["features"][1]
    assert sketch["supportID"] == "base"
    assert sketch["shapeLinks"]["supportFace"]["owner"] == "base"
    return sketch, part


def slot(name, length, width, hole, depth, detached=False):
    sketch, part = read(name, depth + 5)
    area = lambda span, d: span*d + (d*d-hole*hole)*pi/4
    expected = area(length, width)*depth
    expected += area(62 if detached else length, 26 if detached else width)*5
    assert abs(part.Volume-expected) < 0.001, (name, part.Volume, expected)
    assert sketch.get("convertInner") is (None if detached else True)
    assert len(sketch["net"]["edges"]) == 4 and len(sketch["contours"]) == 1
    surfaces = [f.Surface for f in part.Faces if isinstance(f.Surface, Part.Cylinder)]
    radii = {round(s.Radius, 6) for s in surfaces}
    assert radii == {hole/2, width/2, (13 if detached else width/2)}, radii
    ends = [s.Center for s in surfaces if abs(s.Radius-width/2) < 1e-6]
    assert len(ends) >= 2
    for p in ends:
        assert abs(hypot(p.x, p.y)-length/2) < 1e-5
        assert abs(degrees(atan2(p.y, p.x)) % 180-25) < 1e-5
    for z in (0.5, depth+2):
        assert not part.isInside(App.Vector(0, 0, z), 1e-6, False)
        assert part.isInside(App.Vector(hole/2+0.05, 0, z), 1e-6, False)
    print("PASS", name, "angled sides, bore, height and volume", round(part.Volume, 6))


slot("Initial", 42, 22, 8, 8)
slot("Follow", 62, 26, 12, 13)
slot("Detached", 76, 32, 12, 10, detached=True)
sketch, oval = read("Oval", 10)
assert sketch["net"]["edges"][0]["source"]["kind"] == 10
assert abs(oval.Volume - 1710*pi) < 1e-4, oval.Volume
assert abs(oval.BoundBox.XLength - 18) < 1e-4 and abs(oval.BoundBox.YLength - 38) < 1e-4
print("PASS elliptical prism dimensions and exact volume", round(oval.Volume, 6))
sketch, free = read("Spline", 9)
assert sketch["net"]["edges"][0]["source"]["kind"] == 11
caps = [f for f in free.Faces if isinstance(f.Surface, Part.Plane) and f.BoundBox.ZLength < 1e-5]
assert len(caps) == 2 and abs(caps[0].Area - caps[1].Area) < 0.001
assert all(any(isinstance(e.Curve, Part.BSplineCurve) for e in face.Edges) for face in caps)
for x, y in [(-12, 0), (-4, -10), (8, -5), (15, 4), (3, 12), (-6, 7)]:
    for cap in caps:
        point = Part.Vertex(App.Vector(x, y, cap.BoundBox.ZMin))
        assert point.distToShape(cap.OuterWire)[0] < 0.0001
print("PASS closed spline top and bottom, matching areas and twelve interpolation points")
