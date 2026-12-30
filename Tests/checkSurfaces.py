"""Independent STEP tests of the surface repair sample and downstream volume."""
from pathlib import Path
import json
import sys
sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part

root=Path(sys.argv[1])
def shape(name,count,volume):
    doc=json.loads((root/(name+'.axis')).read_text())
    assert doc['revision']==27 and doc['features'][-1]['surfaceSpec']
    obj=Part.read(str(root/(name+'.step')))
    assert obj.isValid() and len(obj.Solids)==count
    assert all(s.isClosed() for s in obj.Solids)
    assert abs(sum(s.Volume for s in obj.Solids)-volume)<1e-4
    print('PASS',name,count,'solids',volume,'mm3',round(obj.Area,5),'mm2')
    return obj

a=shape('Open',0,0)
assert len(a.Faces)==5 and abs(a.Area-5600)<1e-5
edges=[e for e in a.Edges if len(a.ancestorsOfType(e,Part.Face))==1]
assert len(edges)==4 and all(abs(e.CenterOfMass.z-10)<1e-6 for e in edges)
assert abs(sum(e.Length for e in edges)-240)<1e-5
for name,width,h in [('Sealed',80,10),('Changed',96,14),('Repaired',80,10)]:
    s=shape(name,1,width*40*h)
    assert len(s.Faces)==6 and abs(s.Area-2*(40*width+40*h+width*h))<1e-4
    assert s.isInside(App.Vector(0,0,h-.01),1e-7,False)
    assert all(len(s.ancestorsOfType(e,Part.Face))==2 for e in s.Edges)
b=shape('Double',2,41600)
assert sorted(round(x.CenterOfMass.z,5) for x in b.Solids)==[5,15]
assert sorted(round(x.BoundBox.ZLength,5) for x in b.Solids)==[3,10]
c=shape('Void',1,31400)
assert len(c.Shells)==2
for z,expected in [(3.49,True),(3.51,False),(6.49,False),(6.51,True)]:
    assert c.isInside(App.Vector(0,0,z),1e-7,False)==expected
print('PASS 240 mm open rim, three closed blocks, symmetric thickness and both sides of the internal cavity')
