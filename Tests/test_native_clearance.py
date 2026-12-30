"""Independent checks for native, separately displayed construction bodies."""

import math
import os
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeDepth as nd
import NativeOriginal as orig
import NativeShell as shell
import NativeGeometry as geom
import NativeFeatureReader as fr
import NativeOptics as optics
import NativeBodyEdit as body


class LoftMeasures(unittest.TestCase):
    def test_constant_rectangle(self):
        pts = {
            i: (x, y, z)
            for i, (x, y, z) in enumerate((x, y, z) for x in (0, 5) for y in (0, 3) for z in (0, 2))
        }
        sides = [(0, 1, 5, 4), (2, 3, 7, 6), (0, 2, 6, 4), (1, 3, 7, 5)]
        self.assertEqual(shell.shell_measures(0, pts, sides), (-30, 38))
        pts[0] = (0, 1, 0)
        with self.assertRaises(ValueError):
            shell.shell_measures(0, pts, sides)

    def test_incomplete_renamed_part(self):
        part = shell.Shell([], (), (), faces=((1, 2, 3),))
        self.assertTrue(part.match_cache([1, 1], [1, 1, 2]))
        self.assertFalse(part.match_cache([1, 1], [1, 2, 3]))
        self.assertFalse(part.match_cache([1, 1], [1, 1, 2, 3]))


@unittest.skipUnless(os.getenv("AXIS_FEATURE_PROJECT"), "Optional native project")
class ClearanceCases(unittest.TestCase):
    def setUp(self):
        self.main = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve()
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.tmp = Path(temp.name)

    def test_visible_parts_keep_their_hardware(self):
        for name, key, val in [
            ("小装甲板", "EH60D1", 0.15),
            ("小装甲板-改1.15", "EH60D1", 0.32),
            ("工业相机8mm镜头", "EV85D2", 212),
            ("RoboMaster相机图传模块 VT03", "EV85D2", 135),
        ]:
            with self.subTest(name=name):
                p = self.main.parent / (name + ".SLDPRT")
                part = p.read_bytes()
                history = fr.records([p], wires=True)[str(p)]
                d = orig.controls(p, part, history)["fields"][0]
                self.assertEqual(key, d["key"])
                ref = orig.payload(part)
                for i, m in enumerate((val, d["mm"])):
                    raw = p.read_bytes()
                    target = self.tmp / f"{name}-{i}.SLDPRT"
                    sig = nd.digest(raw)
                    nd.save(p, target, dict(sourceSHA=sig, part=str(p), partSHA=sig, fields={key: m}))
                    p = target
                    r = p.read_bytes()
                    history = fr.records([p], wires=True)[str(p)]
                    self.assertEqual(orig.controls(p, r, history)["fields"][0]["mm"], m)
                    s = orig.payload(r)
                    self.assertEqual(
                        [q for t, q in optics.prism.table_boxes(s[nd.DISPLAY])],
                        [q for t, q in optics.prism.table_boxes(ref[nd.DISPLAY])],
                    )
                    self.assertNotEqual(s[nd.BODY], orig.payload(raw)[nd.BODY])
                    if name.startswith("Robo"):
                        report = body.solid(optics.check_dome(s[nd.BODY]), precise=True)[0]
                        self.assertAlmostEqual(report["volume_mm3"], math.tau * (m / 2) ** 3 / 3, places=5)
                        old, new = [
                            next(q for q in geom.parse(geom.transmit(k[nd.BODY], 0)) if q.name == "SPHERE")
                            for k in (ref, s)
                        ]
                        for t in ("axis", "x_axis", "centre"):
                            self.assertEqual(old.values[t], new.values[t])
                for before, after in zip(
                    *[geom.parse(geom.transmit(r[nd.BODY], 0)) for r in (ref, s)], strict=True
                ):
                    self.assertEqual((before.name, before.index), (after.name, after.index))
                    for name in ("radius", "pvec", "centre"):
                        if name in before.values:
                            self.assertTrue(
                                nd.similar((before.values[name],), (after.values[name],))
                                if name == "radius"
                                else math.dist(before.values[name], after.values[name]) < 1e-9
                            )

    def test_both_parent_bounds_and_renamed_cache(self):
        part = self.main.parent / "小装甲板-改1.15.SLDPRT"
        out = self.tmp / "native"
        result = nd.save(
            self.main,
            out,
            dict(
                part=str(part),
                partSHA=nd.digest(part.read_bytes()),
                sourceSHA=nd.digest(self.main.read_bytes()),
                fields={"EH60D1": 0.265},
            ),
        )
        self.assertEqual(
            set(result["updated"]), {self.main.name, "底盘总装.SLDASM", "装甲模块-改1.15.SLDASM"}
        )
        for name in result["updated"]:
            a, b = [nd.read_blocks((tree / name).read_bytes()) for tree in (self.main.parent, out)]
            self.assertEqual(nd.tree_bytes(a), nd.tree_bytes(b))
            self.assertNotEqual(nd.find_block(a, nd.DISPLAY).crc, nd.find_block(b, nd.DISPLAY).crc)

    def test_oversized_field_is_refused(self):
        p = self.main.parent / "工业相机8mm镜头.SLDPRT"
        out = self.tmp / "bad.SLDPRT"
        sig = nd.digest(p.read_bytes())
        with self.assertRaises(ValueError):
            nd.save(p, out, dict(part=str(p), partSHA=sig, sourceSHA=sig, fields={"EV85D2": 325}))
        self.assertFalse(out.exists())


if __name__ == "__main__":
    unittest.main()
