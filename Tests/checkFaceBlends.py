"""Measure end fillets from exact cylinders after STEP interchange."""
from pathlib import Path
from math import pi
import json
import sys

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part


def verify(folder, name, depth, full):
    project=json.loads((folder/(name+'.axis')).read_text())
    assert project["revision"]>=17
    op=project["features"][1]
    assert op["p"]["blendStyle"]==(2 if full else 1)
    assert set(op["shapeLinks"])==({"sideA","sideB","middleFace"} if full else {"sideA","sideB"})
    body=Part.read(str(folder/(name+'.step')))
    assert body.isValid() and len(body.Solids)==1 and body.Solids[0].isClosed()
    box=body.optimalBoundingBox(False)
    assert abs(box.XLength-80)+abs(box.YLength-20)+abs(box.ZLength-depth)<1.e-4
    cylinders=[f for f in body.Faces if isinstance(f.Surface,Part.Cylinder)]
    assert len(cylinders)==2
    pin=next(f for f in cylinders if abs(f.Surface.Radius-5)<1.e-5)
    center=pin.Surface.Center
    assert abs(center.x-28)+abs(center.z-12)<1.e-5 and abs(pin.Area-200*pi)<1e-4
    face=next(f for f in cylinders if abs(f.Surface.Radius-5)>1.e-5)
    radius=depth/2 if full else 4
    angle=pi if full else pi/2
    c=face.Surface
    assert abs(c.Axis.y)>0.999999 and abs(c.Radius-radius)<1.e-6
    x=40-radius if full else -40+radius
    z=depth-radius
    assert abs(c.Center.x-x)+abs(c.Center.z-z)<1.e-5
    assert abs(face.Area-angle*radius*20)<1.e-4
    removed=radius**2*(1-pi/4)*(2 if full else 1)
    target=20*(80*depth-removed-25*pi)
    assert abs(body.Volume-target)<1.e-4
    # At both tangencies the cylinder's outward normal matches its adjacent plane.
    for normal in [(0,0,1), (0,0,-1) if full else (-1,0,0)]:
        direction=App.Vector(*normal)
        pt=App.Vector(x+normal[0]*radius,0,z+normal[2]*radius)
        u,v=c.parameter(pt)
        assert face.normalAt(u,v).dot(direction)>.99999
        assert any(isinstance(f.Surface,Part.Plane) and f.distToShape(Part.Vertex(pt))[0]<1e-5 and
                   f.normalAt(0,0).dot(direction)>.99999 for f in body.Faces)
    print(f"{name}: R{radius:g}, center ({x:g}, {z:g}) mm in XZ, axis Y, bore Ø10, tangent area {face.Area:.6f} mm², volume {body.Volume:.6f} mm³")


if __name__=='__main__':
    for test in [('Lug',24,True),('LugTall',30,True),('LugFace',30,False)]:
        verify(Path(sys.argv[1]),*test)
    print('PASS two complete semicircular ends and one adjacent fillet, six tangencies, pin, axes and volumes')
