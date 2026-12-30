"""Read STEP independently and verify the four angled contact surfaces."""
import json
from math import pi
from pathlib import Path
import sys

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD
import Part

def verify(root):
    project=json.loads((root/"Inclined.axis").read_text())
    assert project['revision']>=13
    posts=[f for f in project['features'] if f.get("other")=="roof" and f["p"].get("limitPlane")==4]
    assert len(posts)==4
    shape=Part.read(str(root/"Inclined.step"))
    assert shape.isValid() and len(shape.Solids)==6
    assert all(s.isClosed() for s in shape.Solids)
    centers=set()
    for solid in shape.Solids:
        surfaces=[f.Surface for f in solid.Faces if isinstance(f.Surface,Part.Cylinder)]
        if len(surfaces)!=1 or abs(surfaces[0].Radius-7)>1e-6:
            continue
        circle=surfaces[0]
        x,y=circle.Center.x,circle.Center.y
        cap=[f for f in solid.Faces if isinstance(f.Surface,Part.Plane) and f.CenterOfMass.z>10]
        assert len(cap)==1
        face=cap[0]
        normal=face.normalAt(0,0)
        assert max(abs(normal.x+0.28),abs(normal.y),abs(normal.z-0.96))<1e-7
        c=face.CenterOfMass
        assert abs(c.z-49-0.28/0.96*c.x)<1e-6
        assert abs(face.Area-pi*7**2/0.96)<1e-6
        assert abs(solid.optimalBoundingBox(False,False).ZMin-9)<1e-6
        expected=pi*7**2*(40+0.28/0.96*x)
        assert abs(solid.Volume-expected)<1e-5
        print(f"({x:+.3f}, {y:+.3f}) mm  cap z={c.z:.6f} mm  volume={solid.Volume:.6f} mm³  ΔV={abs(solid.Volume-expected):.3g}")
        centers.add((round(x,6),round(y,6)))
    assert centers=={(x,y) for x in (-40,40) for y in (-20,20)}
    print("PASS six closed solids, four centers, seat heights, angled planes, contact areas and volumes")

if __name__=="__main__":
    verify(Path(sys.argv[1] if len(sys.argv)>1 else ".build/testUI").resolve())
