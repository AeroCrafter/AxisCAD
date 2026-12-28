from pathlib import Path
import hashlib,sys,subprocess,tarfile
work=Path(sys.argv[1])
tgz=work/'occt7.tar.gz'
if not tgz.exists():
    subprocess.run(['curl','--fail','--location','--show-error','--output',str(tgz),'https://codeload.github.com/Open-Cascade-SAS/OCCT/tar.gz/refs/tags/V7_8_1'],check=True)
if hashlib.sha256(tgz.read_bytes()).hexdigest()!='7321af48c34dc253bf8aae3f0430e8cb10976961d534d8509e72516978aa82f5':
    sys.exit('OCCT archive differs. Check V7_8_1 before updating headers.')
h=work/'headers'
h.mkdir(parents=True,exist_ok=True)
seen=set()
with tarfile.open(tgz) as tar:
    for f in tar:
        if not f.isfile():continue
        p=Path(f.name)
        if p.name in ['LICENSE_LGPL_21.txt','OCCT_LGPL_EXCEPTION.txt']:
            (work/p.name).write_bytes(tar.extractfile(f).read())
        if '/src/' in f.name and p.suffix in ('.h','.hpp','.lxx','.hxx','.gxx','.pxx','.inc') and p.name not in seen:
            (h/p.name).write_bytes(tar.extractfile(f).read())
            seen.add(p.name)
