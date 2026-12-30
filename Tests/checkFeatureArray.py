"""Independent STEP measurements for patterned cuts, local overrides and solid instances."""
import json
import math
import sys
from pathlib import Path

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part

root = Path(sys.argv[1])


def model(name, n, v):
    data = json.loads((root / (name + ".axis")).read_text())
    assert data["revision"] == 25 and "arraySpec" in data["features"][-1]
    shape = Part.read(str(root / (name + ".step")))
    assert shape.isValid() and len(shape.Solids) == n
    assert all(s.isClosed() and s.Volume > 0 for s in shape.Solids)
    assert abs(shape.Volume-v) < 0.0001, (name, shape.Volume, v)
    print("PASS", name, n, "solids", round(shape.Volume, 6), "mm3")
    return data["features"][-1], shape


def check_cylinders(shape, expected, depth, raised=False):
    located = set()
    for face in shape.Faces:
        surface = face.Surface
        if not isinstance(surface, Part.Cylinder) or surface.Radius > 10:
            continue
        assert abs(surface.Radius-3) < 1e-6 and abs(surface.Axis.z) > .999999
        found = round(surface.Center.x, 5), round(surface.Center.y, 5)
        located.add(found)
    assert located == expected, (located, expected)
    for x, y in expected:
        for z in depth:
            for dx in (0, 2.99, 3.01):
                material = shape.isInside(App.Vector(x+dx, y, z), 1e-6, False)
                assert material == ((dx < 3) if raised else (dx > 3)), (x, y, z, dx)


for name, columns, width in [("VariedGrid", 4, 100), ("WiderGrid", 5, 124), ("SeedGrid", 4, 100)]:
    points = {(-30+20*i,-16+16*j) for i in range(columns) for j in range(3) if name!="SeedGrid" or not i or not j}
    if name != "SeedGrid":
        points.remove((10, 0))
        points.remove((-10, 16))
        points.add((-7, 18))
    op, part = model(name, 1, (width*70-len(points)*9*math.pi)*8)
    check_cylinders(part, points, (0.01, 7.99))
    assert part.isInside(App.Vector(10, 0, 4), 1e-6, False)
    if name != "SeedGrid":
        assert len(op["arraySpec"]["changes"])==2 and part.isInside(App.Vector(-10, 16, 4), 1e-6, False)

_, bosses = model("Bosses", 1, 56000+4*4*9*math.pi)
check_cylinders(bosses, {(x,-16) for x in [-30,-10,10,30]}, (8.01,11.99), raised=True)
for name, ticks in [("Eccentric", range(8)), ("Symmetric", [-2,-1,0,1,2])]:
    points = {(round(3+20*math.cos(math.pi*i/4), 5),round(-6+20*math.sin(math.pi*i/4), 5)) for i in ticks}
    op, part = model(name, 1, math.pi*(36*36-9*len(points))*8)
    assert len(op["shapeLinks"]) == 1
    check_cylinders(part, points,(0.01,7.99))
    assert part.isInside(App.Vector(3,-6,4), 1e-6, False)
_, bodies=model("SpacedBodies",3,432)
assert sorted(round(obj.CenterOfMass.x, 6) for obj in bodies.Solids)==[-54,-36,0]
print("PASS 44 bores, four merged bosses, local drift, skipped centres, and three reversed solid stations")
