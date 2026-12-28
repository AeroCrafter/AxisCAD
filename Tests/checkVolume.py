from pathlib import Path
import numpy as np
import re
import sys
t=Path(sys.argv[1])
f=(t/'sample.vtk').read_bytes()
assert f.startswith(b'# vtk DataFile Version 3.0')
dims=tuple(map(int,re.search(rb'DIMENSIONS ([0-9 ]+)\n',f)[1].split()))
assert dims==(50,30,30)
count=int(np.prod(dims))
i=f.index(b'SCALARS Solid');fields=[]
for j,name in enumerate([b'Solid',b'Mach',b'p_over_p0',b'rho_over_rho0',b'U_over_a0']):
    assert f[i:].startswith((b'SCALARS ' if j<4 else b'VECTORS ')+name)
    i=f.index(b'\n',i)+1
    if j<4:i=f.index(b'\n',i)+1
    n=count*(1 if j<4 else 3)
    a=np.frombuffer(f,dtype='>f4',count=n,offset=i)
    i+=n*4+1
    fields.append(a)
    assert np.isfinite(a).all()
assert i==len(f)
mask,ma,p,rho,u=fields
ok=mask==0
assert 0<mask.sum()<count
assert np.all(p[ok]>0) and np.all(rho[ok]>0)
assert np.max(abs(np.linalg.norm(u.reshape(-1,3)[ok],axis=1)/np.sqrt(p[ok]/rho[ok])-ma[ok]))<1e-5
r=np.genfromtxt(t/'sample.csv',delimiter=',',skip_header=1)
assert r.shape==(100,2) and np.isfinite(r).all()
print('VTK readback OK',dims,'solid',int(mask.sum()),'steps',len(r),'last update',r[-1,1])
