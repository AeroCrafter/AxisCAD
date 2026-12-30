"""Measure independent blends and bevels along two parallel edges."""
from pathlib import Path
from math import pi,sqrt
import json
import sys

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD
import Part


def inspect(dirpath, stem):
    doc=json.loads((dirpath/(stem+".axis")).read_text())
    f=doc["features"][1]
    assert doc["revision"]>=16 and f["p"]["edge"]==4
    assert [extra["edge"] for extra in f["extraEdges"]]==[10]
    shape=Part.read(str(dirpath/(stem+".step")))
    assert shape.isValid() and len(shape.Solids)==1 and shape.Solids[0].isClosed()
    bounds=shape.optimalBoundingBox(False)
    assert all(abs(delta)<0.0001 for delta in (bounds.XLength-96,bounds.YLength-44,bounds.ZLength-14))
    cylinders=[face.Surface for face in shape.Faces if isinstance(face.Surface, Part.Cylinder)]
    holes=sorted((round(s.Center.x,4),round(s.Center.y,4),round(s.Radius,4)) for s in cylinders if abs(s.Axis.z)>.99999)
    assert holes==[(x,y,3.5) for x in (-33,33) for y in (-9,9)]
    plain=96*44*14-49*pi*14
    if stem=="GuidePlate":
        assert f["p"]["multipleRadius"]==1 and f["extraEdges"][0]["radius"]==7
        arcs=sorted((round(s.Center.y,4),round(s.Center.z,4),round(s.Radius,4)) for s in cylinders if abs(s.Axis.x)>.99999)
        assert arcs==[(-19.,11.,3.),(15.,7.,7.)],arcs
        expected=plain-96*(9+49)*(1-pi/4)
        print(f"R3 and R7 at the two upper long edges, (y,z,R) = {arcs}")
    else:
        assert f["kind"]=="chamfer"
        planes=[face for face in shape.Faces if isinstance(face.Surface,Part.Plane) and abs(abs(face.Surface.Axis.y)-sqrt(.5))<1e-7]
        assert len(planes)==2 and all(abs(face.Area-96*sqrt(8))<1e-5 for face in planes)
        assert sorted(round(face.CenterOfMass.y,5) for face in planes)==[-21.,21.]
        expected=plain-2*96*2
        print(f"2 × 45° bevels, areas {[round(face.Area,6) for face in planes]} mm²")
    assert abs(shape.Volume-expected)<1e-4,(shape.Volume,expected)
    print(f"{stem}: closed solid, 4 × Ø7 mm, V={shape.Volume:.6f} mm³")


if __name__=="__main__":
    directory=Path(sys.argv[1])
    for name in ("GuidePlate","GuideChamfer"):
        inspect(directory,name)
    print("PASS separate edge radii, paired chamfers, all bore positions, sizes and analytic volumes")
