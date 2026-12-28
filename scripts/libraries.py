"""Collect the linked open source dynamic libraries from the local FreeCAD OCCT runtime."""
import subprocess,shutil,re,sys,os
from pathlib import Path
lib=Path(os.environ.get('OCCT_LIB','/Applications/FreeCAD.app/Contents/Resources/lib'))
base=Path(sys.argv[1]);dest=Path(sys.argv[2])
dest.mkdir(parents=True,exist_ok=True)
seen=set();queue=[base]
while queue:
    links=subprocess.check_output(['otool','-L',*map(str,queue)],text=True)
    queue=[]
    for name in re.findall(r'@rpath/([^ \t]+) ',links):
        if name in seen:continue
        seen.add(name)
        src=lib/name
        assert src.is_file(),src
        queue.append(src)
        if not (dest/name).is_file():shutil.copyfile(src,dest/name)
print(len(seen),'shared libraries')
for item in dest.iterdir():
    if item.name.endswith('.dylib') and item.name in seen:
        if subprocess.run(['codesign','--verify',str(item)],capture_output=True).returncode!=0:
            subprocess.run(['codesign','--force','-s','-','--timestamp=none',str(item)],check=True)
