"""Verify exported wall geometry and reference identity with FreeCAD's STEP reader."""
import json
import sys
from math import pi, isclose
from pathlib import Path

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part

root = Path(sys.argv[1])


def load(name, volume, bounds, removed, different):
    f = json.loads((root / (name + ".axis")).read_text())
    assert f["revision"] == 23
    op = f["features"][-1]
    assert op["kind"] == "shell" and op["target"] == "plate"
    picks = op["shellFaces"]
    assert len(picks) == removed + different
    assert len([p for p in picks if "thickness" not in p]) == removed
    assert len({p["face"] for p in picks}) == len(picks)
    for p in picks:
        mark = op["shapeLinks"]["wall." + p["id"]]
        assert mark["owner"] == op["target"] and mark["index"] == p["face"]
    obj = Part.read(str(root / (name + ".step")))
    assert obj.isValid() and len(obj.Solids) == 1 and obj.Solids[0].isClosed()
    shape = obj.Solids[0]
    assert abs(shape.Volume-volume) < 1e-4, (name, shape.Volume, volume)
    b = shape.BoundBox
    for size, goal in zip([b.XMin, b.YMin, b.ZMin, b.XMax, b.YMax, b.ZMax], bounds):
        assert isclose(size, goal, abs_tol=1e-5), (name, size, goal)
    print("PASS", name, "V=", round(shape.Volume, 6), "references", len(picks))
    return shape, op


def inside(body, x, y, z):
    return body.isInside(App.Vector(x, y, z), 1.e-6, False)


def border(body, coords, direction):
    assert inside(body, *(c - d*0.005 for c, d in zip(coords, direction))), coords
    assert not inside(body, *(c + d*0.005 for c, d in zip(coords, direction))), coords


references = []
for name, half, h, right in [("WallBox", 40, 12, 4), ("DrivenBox", 46, 18, 5)]:
    v = 2*half*40*h - (2*half-right-2)*36*(h-3)
    obj, op = load(name, v, [-half, -20, 0, half, 20, h], 1, 2)
    references.append([p["id"] for p in op["shellFaces"]])
    assert not inside(obj, 0, 0, h-0.05)
    border(obj, [0, 0, 3], [0, 0, 1])
    border(obj, [half-right, 0, h/2], [-1, 0, 0])
    border(obj, [-half+2, 0, h/2], [1, 0, 0])
    border(obj, [0, -18, h/2], [0, 1, 0])
    border(obj, [0, 18, h/2], [0, -1, 0])
assert references[0] == references[1]

closed, _ = load("ClosedOutside", 20736, [-42, -22, -2, 42, 22, 14], 0, 0)
assert len(closed.Shells) == 2 and not inside(closed, 0, 0, 6)
border(closed, [0, 0, 12], [0, 0, -1])
border(closed, [0, 0, 0], [0, 0, 1])
border(closed, [40, 0, 6], [-1, 0, 0])
tube, _ = load("ThroughTube", 129*12*pi, [-23, -23, 0, 23, 23, 12], 2, 1)
r = sorted(set(round(f.Surface.Radius, 5) for f in tube.Faces if isinstance(f.Surface, Part.Cylinder)))
assert r == [20, 23]
for z in (0.005, 6, 11.995):
    assert not inside(tube, 0, 0, z)
    border(tube, [20, 0, z], [-1, 0, 0])
    border(tube, [23, 0, z], [1, 0, 0])
print("PASS 19 material transitions, three bore sections, closed cavity and unchanged reference IDs")
