"""Round feature edits on original user-supplied model histories."""

import os
import math
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeChamfer as chamfer
import NativeDepth as nd
import NativeOriginal as original
import NativeFeatureReader as features
import NativeBodyEdit as body
from NativeGeometry import transmit, parse


class RimChecks(unittest.TestCase):
    def test_inside_chamfer_volume(self):
        c = chamfer.Corner("a", 2, (0, 0, 0), 3, 4, 5, 0.003, 0.0005, 1, 1, -1)
        v, a = c.material_change()
        cone = math.pi * c.depth * (c.rim**2 + c.rim * c.radius + c.radius**2) / 3
        self.assertAlmostEqual(v, math.pi * c.radius**2 * c.depth - cone, places=18)
        self.assertAlmostEqual(c.end, 0.0005)
        self.assertAlmostEqual(c.rim, 0.0035)
        self.assertLess(a, 0.0)


@unittest.skipUnless(os.getenv("AXIS_FEATURE_PROJECT"), "Optional saved native assembly")
class SavedRims(unittest.TestCase):
    def setUp(self):
        self.folder = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve().parent
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.out = Path(temp.name)

    def edit(self, p, edits, n):
        raw = p.read_bytes()
        target = self.out / f"round{n}.SLDPRT"
        sig = nd.digest(raw)
        nd.save(p, target, dict(sourceSHA=sig, part=str(p), partSHA=sig, fields=edits))
        hist = features.records([target], wires=True)[str(target)]
        read = original.controls(target, target.read_bytes(), hist)["fields"]
        vals = {item["key"]: item["mm"] for item in read}
        self.assertTrue(edits.items() <= vals.items())
        self.assertEqual(raw, p.read_bytes())
        return target

    def test_stepped_bore_keeps_its_depth(self):
        part = self.folder / "新髋关节锁盖M27-改1.15.SLDPRT"
        target = part
        for n, e in enumerate(
            [
                {"ER72D3": 26.1},
                {"ER72D7": 1.08},
                {"ER72D3": 26.12, "ER72D7": 1.01},
                {"ER72D3": 26.0, "ER72D7": 1.0},
            ]
        ):
            target = self.edit(target, e, n)
        old, new = [
            body.solid(original.payload(q.read_bytes())[nd.BODY], precise=True)[0] for q in (part, target)
        ]
        for key in ("volume_mm3", "area_mm2", "faces", "edges"):
            self.assertAlmostEqual(old[key], new[key], places=6)

    def test_outer_ring(self):
        target = self.edit(self.folder / "云台夹板.SLDPRT", {"ER71D1": 53.52}, 0)
        s = original.payload(target.read_bytes())
        self.assertAlmostEqual(nd.doubles(s[nd.LW], 4, 10)[3] * 2000, 53.52)

    def test_two_chamfer_faces_follow_one_dimension(self):
        target = self.edit(self.folder / "膝关节轴承座-改7.1.SLDPRT", {"EA126D1": 1.02}, 0)
        source = original.provenance(target)[0]
        entry = chamfer.inspect(
            original.payload(target.read_bytes()), features.records([target])[str(target)], source
        )[0]["EA126D1"]
        self.assertEqual(len(entry[1]), 2)
        self.assertTrue(all(abs(q.depth - 0.00102) < 1.0e-10 for q in entry[1]))

    def test_chamfer_preserves_every_rolling_fillet_record(self):
        part = self.folder / "防松螺母M6-改1.15.SLDPRT"
        saved = self.edit(part, {"EA105D1": 0.52}, 0)

        def changed(p):
            x = transmit(original.payload(p.read_bytes())[nd.BODY], 0)
            return {
                t.index: x[t.start : t.end] for t in parse(x) if t.name in ("BLENDED_EDGE", "SPHERE", "TORUS")
            }

        self.assertTrue(changed(part))
        self.assertEqual(changed(part), changed(saved))


if __name__ == "__main__":
    unittest.main()
