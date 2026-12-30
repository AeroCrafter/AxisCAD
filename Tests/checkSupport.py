"""Check the exact annular boss and offset hole after STEP transfer."""
from pathlib import Path
from math import pi
import json
import sys

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part


def verify(folder, name, depth, through):
    project = json.loads((folder / (name + ".axis")).read_text())
    assert project["revision"] >= 18
    plate, drill, sketch, boss = project["features"]
    assert sketch["supportID"] == plate["id"]
    mark = sketch["shapeLinks"]["supportFace"]
    assert mark["index"] == sketch["p"]["supportFace"] and mark["owner"] == plate["id"]
    assert boss["sketchID"] == sketch["id"] and sketch["basis"] == boss["basis"]
    assert max(abs(a - b) for a, b in zip(sketch["basis"][:3], (0, 0, depth))) < 1e-6
    assert through != drill["skip"]
    shape = Part.read(str(folder / (name + ".step")))
    assert shape.isValid() and len(shape.Solids) == 1 and shape.Solids[0].isClosed()
    box = shape.optimalBoundingBox(False)
    assert abs(box.XLength-80)+abs(box.YLength-40)+abs(box.ZLength-depth-6) < 1e-5
    expect = [(0, 10, depth, depth + 6), (0, 4, depth, depth + 6)]
    if through:
        expect.append((28, 4, 0, depth))
    sides = [f for f in shape.Faces if isinstance(f.Surface, Part.Cylinder)]
    assert len(sides) == len(expect)
    for x, radius, low, high in expect:
        match = [f for f in sides if abs(f.Surface.Center.x-x) < 1e-5 and abs(f.Surface.Radius-radius) < 1e-5]
        assert len(match) == 1
        side = match[0]
        assert abs(side.Surface.Center.y) < 1e-6 and abs(side.Surface.Axis.z) > 0.999999
        bounds = side.optimalBoundingBox(False)
        assert abs(bounds.ZMin-low)+abs(bounds.ZMax-high) < 1e-5
        assert abs(side.Area - 2*pi*radius*(high-low)) < 1e-4
    assert shape.isInside(App.Vector(0,0,depth-1), 1e-6, False)
    assert not shape.isInside(App.Vector(0,0,depth+1), 1e-6, False)
    assert shape.isInside(App.Vector(7,0,depth+1), 1e-6, False)
    assert through != shape.isInside(App.Vector(28,0,depth/2), 1e-6, False)
    target = (3200 - (pi*16 if through else 0))*depth + 84*pi*6
    assert abs(shape.Volume - target) < 1e-4
    print(f"{name}  plate {depth} mm  boss R4–10, z={depth}..{depth+6}  offset bore={through}  volume={shape.Volume:.6f} mm³")
    return mark["index"]


if __name__ == "__main__":
    root = Path(sys.argv[1])
    assert verify(root, "MountPlate", 12, False) != verify(root, "MountRaised", 17, True)
    print("PASS two annular bosses, flat floors, concentricity, through hole and support change")
