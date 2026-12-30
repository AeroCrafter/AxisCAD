"""Verify a rebuilt locating plate without relying on the order of STEP solids."""
from pathlib import Path
import json
from math import pi
import sys

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part


def inspect(directory, label, height):
    project = json.loads((directory / (label+".axis")).read_text())
    features = {f["id"]:f for f in project["features"]}
    assert not features["bore"]["skip"]
    for owner, field, expected in [("right","endFace",4),("left","endVertex",8),("rear","edge",13)]:
        feature = features[owner]
        ref = feature["shapeLinks"][field]
        assert ref["owner"] == "plate" and ref["index"] == feature["p"][field] == expected
    part = Part.read(str(directory / (label+".step")))
    assert part.isValid() and len(part.Solids)==3
    blocks = sorted(part.Solids, key=lambda solid:solid.CenterOfMass.x)
    left, plate, right = blocks
    assert all(s.isClosed() for s in blocks)
    for side,x in [(left,-48),(right,48)]:
        box = side.optimalBoundingBox(False)
        assert abs(side.CenterOfMass.x-x) < 1e-6 and abs(side.CenterOfMass.y)<1e-6
        assert abs(box.ZMin)<1e-6 and abs(box.ZMax-height)<1e-6
        assert abs(side.Volume-16*16*height)<1e-4
        assert side.distToShape(plate)[0]<1e-6 and side.common(plate).Volume<1e-5
    cylinders = [f.Surface for f in plate.Faces if isinstance(f.Surface, Part.Cylinder)]
    assert len(cylinders)==2
    hole, blend = sorted(cylinders,key=lambda c:c.Radius,reverse=True)
    assert abs(hole.Radius-4)<1e-6 and abs(hole.Axis.z)>0.999999 and abs(hole.Center.x)+abs(hole.Center.y)<1e-6
    assert abs(blend.Radius-3)<1e-6 and abs(blend.Axis.x)>0.999999
    assert abs(blend.Center.y-17)<1e-6 and abs(blend.Center.z-height+3)<1e-6
    expected = (80*40-16*pi)*height-80*(3**2)*(1-pi/4)
    assert abs(plate.Volume-expected)<1e-4
    print(f"{label}: z={height} mm, rear R3, axis y={blend.Center.y:.3f} z={blend.Center.z:.3f} mm, bore D8, plate V={plate.Volume:.5f} mm³")


def verify(directory):
    for name in ["Stops","StopsRolled"]:
        doc = json.loads((directory/(name+".axis")).read_text())
        assert doc["features"][4]["shapeLinks"]["edge"]["index"]==10
        assert doc["features"][2]["shapeLinks"]["endFace"]["index"]==5
        assert doc["features"][3]["shapeLinks"]["endVertex"]["index"]==6
    inspect(directory, "StopsDrilled", 12)
    inspect(directory, "StopsRaised", 17)
    print("PASS independent STEP checks of the actual fillet side, bore, two linked stops, heights and contact")


if __name__=="__main__":
    verify(Path(sys.argv[1]))
