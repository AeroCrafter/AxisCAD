"""Reopen the three AXIS_FLOW_TEST STEP files in FreeCAD, outside AxisCAD."""
from pathlib import Path
from math import pi, isclose
import sys

sys.path.append("/Applications/FreeCAD.app/Contents/Resources/lib")
import FreeCAD  # Register OCC types before importing Part.
import Part

folder = Path(sys.argv[1])
for name, volume, radius in (
    ("Plate", (90 * 40 - 6**2 * pi) * 12, 6),
    ("Arc", (20 * 10 + 10**2 * pi / 4) * 10, 10),
    ("Circle", 12**2 * pi * 10, 12),
):
    shape = Part.read(str(folder / (name + ".step")))
    assert shape.isValid() and len(shape.Solids) == 1, name
    assert all(shell.isClosed() for shell in shape.Shells), name
    assert isclose(shape.Volume, volume, abs_tol=0.001), (name, shape.Volume, volume)
    walls = [f.Surface for f in shape.Faces if isinstance(f.Surface, Part.Cylinder)]
    assert walls and all(isclose(w.Radius, radius, abs_tol=1e-6) for w in walls), name
    print(f"PASS {name}  1 closed solid  R{radius}  {shape.Volume:.6f} mm³")
