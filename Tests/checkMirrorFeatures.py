"""Check placement, every bore, thickness, seed exclusion and merged or separate solids."""
import json
import sys
from math import pi
from pathlib import Path

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part

root = Path(sys.argv[1])


def read(name, bodies, expected):
    design = json.loads((root / (name + ".axis")).read_text())
    assert design["revision"] == 24
    mirror = design["features"][-1]
    assert mirror["kind"] == "mirror"
    shape = Part.read(str(root / (name + ".step")))
    assert shape.isValid() and len(shape.Solids) == bodies
    assert all(f.isClosed() for f in shape.Solids)
    assert abs(shape.Volume - expected) < 0.0001, (name, shape.Volume, expected)
    print("PASS", name, bodies, "solids", round(shape.Volume, 6), "mm3")
    return mirror, shape


def holes(name, xs, thickness, seed_only=False, pair=False, radius=4):
    positions = {(-xs, 12, radius), (xs, 12, radius), (0, -15, 3)}
    if not pair:
        positions.add((-xs, -12, radius))
        if not seed_only:
            positions.add((xs, -12, radius))
    volume = thickness*(80*50 - pi*sum(r*r for x, y, r in positions))
    op, body = read(name, 1, volume)
    actual = set()
    for f in body.Faces:
        c = f.Surface
        if not isinstance(c, Part.Cylinder):
            continue
        assert abs(c.Axis.z) > 0.999999
        actual.add((round(c.Center.x, 5), round(c.Center.y, 5), round(c.Radius, 5)))
    assert positions == actual, (name, sorted(actual))
    assert abs(body.BoundBox.ZLength-thickness) < 1e-5
    for x, y, r in positions:
        for z in (0.01, thickness-0.01):
            assert not body.isInside(App.Vector(x, y+r-0.01, z), 1e-6, False)
            assert body.isInside(App.Vector(x, y+r+0.01, z), 1e-6, False)
    if name == "FaceBore":
        assert len(op["shapeLinks"]) == 1 and op["mirrorSpec"]["group"] == "faces"
    if name in ("FourHoles", "ChangedHoles", "SeedOnly"):
        assert op["mirrorSpec"]["features"] == ["bore"]
        assert op["mirrorSpec"]["seedOnly"] == seed_only


holes("FourHoles", 24, 8)
holes("ChangedHoles", 27, 8, radius=5)
holes("SeedOnly", 27, 8, True, radius=5)
holes("FaceBore", 24, 8, pair=True)
for name, z in (("Touching", 16), ("Taller", 22)):
    op, shape = read(name, 1, z*(4000-25*pi))
    assert len(op["shapeLinks"]) == 1 and op["mirrorSpec"]["merge"]
    assert abs(shape.BoundBox.ZLength-z) < 1e-5
    sets = {(round(f.Surface.Center.x), round(f.Surface.Center.y), round(f.Surface.Radius))
            for f in shape.Faces if isinstance(f.Surface, Part.Cylinder)}
    assert sets == {(-24, 12, 4), (0, -15, 3)}
    for x,y,r in sets:
        for level in [0.01, z/2, z-0.01]:
            assert not shape.isInside(App.Vector(x, y, level), 1e-6, False)
            assert shape.isInside(App.Vector(x+r+0.01, y, level), 1e-6, False)

_, split = read("FourBodies", 4, 19200)
assert {(round(p.CenterOfMass.x), round(p.CenterOfMass.y)) for p in split.Solids} == {
    (-20, -10), (20, -10), (-20, 10), (20, 10)}
_, joined = read("Joined", 1, 19200)
assert len(joined.Faces) == 6 and (joined.Solids[0].CenterOfMass-App.Vector(0,0,3)).Length < 1e-5
assert abs(joined.BoundBox.XLength-80)<1e-5 and abs(joined.BoundBox.YLength-40)<1e-5
_, placed = read("Datum", 2, 9600)
assert sorted(round(p.CenterOfMass.x, 6) for p in placed.Solids) == [-34, 20]
print("PASS every bore position, radius, inside/outside transition, shared faces and datum centres")
