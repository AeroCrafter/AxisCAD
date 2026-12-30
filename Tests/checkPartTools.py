"""Round-trip the pattern, point layout and letter as neutral CAD geometry."""
import json
import sys
from math import pi
from pathlib import Path

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part

root = Path(sys.argv[1])


def read(name):
    project = json.loads((root / (name + ".axis")).read_text())
    body = Part.read(str(root / (name + ".step")))
    assert body.isValid() and body.Solids
    assert all(s.isClosed() and s.Volume > 0 for s in body.Solids)
    return project, body


def cylinder_locations(shape, radius):
    cylinders = [f.Surface for f in shape.Faces if isinstance(f.Surface, Part.Cylinder)]
    assert all(abs(c.Radius - radius) < 1e-6 and abs(c.Axis.z) > 0.999999 for c in cylinders)
    return sorted((round(c.Center.x, 5), round(c.Center.y, 5)) for c in cylinders)


array, cylinders = read("Pattern")
assert len(cylinders.Solids) == 6
assert cylinder_locations(cylinders, 5) == [(x, y) for x in (-25, 0, 25) for y in (0, 20)]
assert abs(cylinders.Volume - 1200*pi) < 1e-5
print(f"Pattern  3 × 2, pitch 25 × 20 mm, six closed solids, V={cylinders.Volume:.6f} mm³")

pins, plate = read("Pins")
assert len(plate.Solids) == 1 and pins["features"][-1]["points"] == [[-18, 0], [18, 0]]
assert cylinder_locations(plate, 3) == [(-18, 0), (18, 0)]
assert abs(plate.Volume - (32000 - 180*pi)) < 1e-5
print(f"Pins  two Ø6 through holes, centre spacing 36 mm, V={plate.Volume:.6f} mm³")

glyph, letter = read("Letter")
assert len(letter.Solids) == 1 and glyph["revision"] >= 19
box = letter.optimalBoundingBox(False)
assert abs(box.YLength - 16) + abs(box.ZLength - 3) < 1e-4
assert not letter.isInside(box.Center, 1e-6, False)
caps = [f for f in letter.Faces if isinstance(f.Surface, Part.Plane)
        and abs(f.normalAt(0, 0).z) > .999999]
assert len(caps) == 2 and all(len(f.Wires) == 2 for f in caps)
assert abs(letter.Volume - caps[0].Area * 3) < 1e-4
print(f"Letter O  16 mm high × 3 mm deep, two closed loops on both caps, V={letter.Volume:.6f} mm³")
print("PASS pattern centres, diameters, point layout, hollow glyph and three BRep volumes")
