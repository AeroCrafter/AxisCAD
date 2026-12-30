"""FreeCAD STEP checks for the Hole Wizard. Run with the WIZARD test output folder."""
from pathlib import Path
import sys
import math
import json
sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD as App
import Part

root=Path(sys.argv[1])
checks=0

def read(name,h,vol):
    model=json.loads((root/(name+'.axis')).read_text())
    shape=Part.read(str(root/(name+'.step')))
    assert shape.isValid() and len(shape.Solids)==1 and shape.Solids[0].isClosed()
    assert model['revision']==26
    assert max(abs(a-b) for a,b in zip((shape.BoundBox.XLength,shape.BoundBox.YLength,shape.BoundBox.ZLength),(100,60,h)))<1e-5
    assert abs(shape.Volume-vol)<1e-4,(name,vol,shape.Volume)
    print('PASS',name,'1 closed solid',round(shape.Volume,6),'mm3')
    return shape,model['features']

def matter(obj,x,y,z,expected=True):
    global checks
    actual=obj.isInside(App.Vector(x,y,z),1e-7,False)
    assert actual==expected,(x,y,z,actual,expected)
    checks+=1

def radius(obj,x,y,z,r):
    # Probe either side of the modeled surface away from the seam.
    angle=.76
    for offset in [-.004,.004]:
        matter(obj,x+(r+offset)*math.cos(angle),y+(r+offset)*math.sin(angle),z,offset>0)

def annulus(a,b):
    return math.pi*(b-a)**2*(b+2*a)/3

def ring(h):
    return math.pi*(3.3**2*h+(5.5**2-3.3**2)*6.5)+annulus(3.3,4.3)

def socket(obj,x,y,h):
    radius(obj,x,y,.15,4.15)
    radius(obj,x,y,.78,3.52)
    radius(obj,x,y,1.02,3.3)
    radius(obj,x,y,h-6.51,3.3)
    radius(obj,x,y,h-6.49,5.5)
    radius(obj,x,y,h-.01,5.5)

skipped=None
for title,h,x,y in (('Skipped',16,34,18),('Adjusted',20,37,21),('Detached',22,37,21)):
    obj,fs=read(title,h,6000*h-3*ring(h))
    drill=fs[-1]
    keys={(round(i),round(j)) for i,j in drill['points']}
    corners={(dx*x,dy*y) for dx in [1,-1] for dy in [1,-1]}
    assert len(keys)==3 and len(corners-keys)==1
    missing=next(iter(corners-keys))
    side=(math.copysign(1,missing[0]),math.copysign(1,missing[1]))
    if skipped is not None:assert side==skipped
    skipped=side
    if title!='Detached':
        assert drill['holeLocations']['source']=='stations'
        assert len(drill['holeLocations']['skipped'])==1
    else:
        assert 'holeLocations' not in drill and fs[1]['p']['w']==52
    for a,b in keys:socket(obj,a,b,h)
    matter(obj,*missing,h/2)

for title,pilot,pitch in (('WizardPlate',3.4,1.25),('Fine',3.5,1)):
    tip=pilot/math.tan(math.radians(59))
    removed=math.pi*pilot**2*(12+tip/3)+annulus(pilot,4.2)
    obj,fs=read(title,16,96000-4*ring(16)-removed)
    for x in [-34,34]:
        for y in [-18,18]:
            socket(obj,x,y,16)
    assert fs[-1]['wizardSize']['pitch']==pitch and fs[-1]['p']['threadDepth']==9
    radius(obj,0,0,15.9,4.1)
    radius(obj,0,0,15,pilot)
    radius(obj,0,0,4.01,pilot)
    radius(obj,0,0,4-tip*.5,pilot*.5)
    matter(obj,0,0,4-tip-.005)
    matter(obj,0,0,4-tip+.005,False)

for title,r in (('Dowel',2.5),('LooseFit',3.5)):
    obj,fs=read(title,16,96000-4*math.pi*r*r*16)
    for x in [-34,34]:
        for y in [-18,18]:
            for z in (.01,8,15.99):
                radius(obj,x,y,z,r)
print('PASS',checks,'material probes including free exits, socket shoulders, blind tip and preserved skipped station')
