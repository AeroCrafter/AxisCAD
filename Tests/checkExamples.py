"""Read the examples emitted by AXIS_VERIFY_EXPORT=1 using FreeCAD's Python."""
import json
from pathlib import Path
import sys

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD
import Part


def verify(folder):
    examples=json.loads((folder/"Expected.json").read_text())
    assert len(examples)==6
    for row in examples:
        path=folder/row["name"]
        model=json.loads(path.with_suffix(".axis").read_text())
        assert model["revision"]==row["revision"]
        shape=Part.read(str(path.with_suffix(".step")))
        assert shape.isValid(),row["name"]
        assert all(s.isClosed() for s in shape.Solids),row["name"]
        assert len(shape.Solids)==row["solids"],row["name"]
        err=abs(shape.Volume-row["volume"])/row["volume"]
        b=shape.optimalBoundingBox(False,False)
        actual=[b.XMin,b.YMin,b.ZMin,b.XMax,b.YMax,b.ZMax]
        deviation=max(abs(a-x) for a,x in zip(actual,row["lo"]+row["hi"]))
        print(f'{row["name"]}  V={shape.Volume:.6f} mm³  ΔV/V={err:.3g}  Δbox={deviation:.6g} mm',flush=True)
        assert err<1.e-5,row["name"]
        assert deviation<.01,row["name"]
    print("PASS FreeCAD STEP readback, solids, volume, position and size")


if __name__=="__main__":
    verify(Path(sys.argv[1] if len(sys.argv)>1 else ".build/testUI/Examples").resolve())
