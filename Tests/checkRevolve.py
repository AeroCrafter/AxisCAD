"""Independent inspection of the return bend assembled with two stops."""
from pathlib import Path
from math import pi
import json
import sys
sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD
import Part

def verify(directory):
    doc = json.loads((directory/"Turn.axis").read_text())
    assert doc['revision'] >= 14
    refs = doc['features'][3]['revolveRefs']
    assert {r["body"] for r in refs.values()} == {"lug0", "lug1"}
    shape = Part.read(str(directory/"Turn.step"))
    assert len(shape.Solids) == 3 and shape.isValid()
    sweep, *blocks = sorted(shape.Solids, key=lambda s:-s.Volume)
    assert all(part.isClosed() for part in shape.Solids)
    assert abs(sweep.Volume-3600*pi)<1.e-5
    radii = sorted(f.Surface.Radius for f in sweep.Faces if isinstance(f.Surface,Part.Cylinder))
    assert len(radii)==2 and abs(radii[0]-24)<1.e-6 and abs(radii[1]-36)<1.e-6
    b=sweep.optimalBoundingBox(False,False)
    assert max(abs(a-e) for a,e in zip([b.XMin,b.YMin,b.ZMin,b.XMax,b.YMax,b.ZMax],[0,-36,-5,36,36,5]))<1e-6
    for part in blocks:
        assert abs(part.Volume-(2400-90*pi))<1.e-5
        assert part.distToShape(sweep)[0]<1.e-6
        assert abs(sweep.common(part).Volume)<1.e-6
        bore = [f.Surface for f in part.Faces if isinstance(f.Surface,Part.Cylinder)]
        assert len(bore)==1
        assert abs(bore[0].Radius-3)<1.e-5 and abs(bore[0].Center.x+12)<1.e-5
        assert abs(abs(bore[0].Center.y)-30)<1.e-5
    print(f"PASS three solids, radii {radii}, return bend V={sweep.Volume:.7f} mm³, two Ø6 holes, exact contact without penetration")

if __name__=='__main__':
    verify(Path(sys.argv[1] if len(sys.argv)>1 else ".build/testUI").resolve())
