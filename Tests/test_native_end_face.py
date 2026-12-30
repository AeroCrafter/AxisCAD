"""Exercise local depth, concentric cross-drill and mirrored-body edits."""

import json
import math
import os
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeDepth as nd
import NativeFeatureReader as fr
import NativeMidpoint as mid
import NativeOriginal as original


class CrossBore(unittest.TestCase):
    def test_intersection_is_counted_once(self):
        volume, area = mid.section(5, 10, 1.6)
        self.assertAlmostEqual(10**3 + volume, 805.066634, places=5)
        self.assertAlmostEqual(600 + area, 766.44875, places=5)


@unittest.skipUnless(os.getenv("AXIS_FEATURE_PROJECT"), "Optional saved native assembly")
class EndFaces(unittest.TestCase):
    def setUp(self):
        self.project = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = Path(folder.name)

    def edit(self, name, fields, project=True):
        p = self.project.with_name(name)
        inp = self.project if project else p
        dst = self.dir / ("project" if project else name)
        sig = nd.digest(p.read_bytes())
        result = nd.save(
            inp, dst, dict(sourceSHA=nd.digest(inp.read_bytes()), part=str(p), partSHA=sig, fields=fields)
        )
        self.assertEqual(nd.digest(p.read_bytes()), sig)
        out = dst / p.name if project else dst
        hist = fr.records([out], wires=True)[str(out)]
        observed = {f["key"]: f["mm"] for f in original.controls(out, out.read_bytes(), hist)["fields"]}
        for key, val in fields.items():
            self.assertAlmostEqual(observed[key], val)
        return out, hist, result

    def test_annular_cut_moves_its_two_mirrored_floors(self):
        from NativeExtruded import table_boxes

        out, tree, _ = self.edit("6707轴承 35-44-5.SLDPRT", {"E94D1": 0.22}, False)
        s = original.payload(out.read_bytes())
        faces = [round(b[5] * 1000, 6) for t, b in table_boxes(s[nd.DISPLAY]) if nd.near(b[5], b[8])]
        self.assertIn(2.28, faces)
        self.assertIn(-2.28, faces)

    def test_lid_moves_with_its_support_sketch(self):
        _, h, res = self.edit("弹仓盖板.SLDPRT", {"E109D1": 1.52})
        slot = next(row for row in h if row["number"] == "235")
        self.assertAlmostEqual(slot["plane"][0][2], 0.00152)
        self.assertEqual(sum(len(x["mates"]) for x in res["solved"]), 4)
        self.assertAlmostEqual(math.hypot(*res["solved"][0]["shiftMM"]), 0.02, places=7)

    def test_bolt_uses_only_the_referenced_configuration(self):
        name = "螺栓M4-8.SLDPRT"
        part = self.project.with_name(name)
        out, history, _ = self.edit(name, {"ES11.32": 8.2}, False)

        def untouched(raw):
            return {q.name: q.raw() for q in nd.read_blocks(raw) if q.name.startswith("Contents/Config-13")}

        old = untouched(part.read_bytes())
        self.assertTrue(old)
        self.assertEqual(old, untouched(out.read_bytes()))
        sizes = {r["config"]: r["dimensions"][0]["value"] for r in history if r["number"] == "32"}
        self.assertAlmostEqual(sizes["M4*8"], 0.0082)
        self.assertAlmostEqual(sizes["M4*16"], 0.016)

    def test_mirror_rebuild(self):
        _, _, result = self.edit("张紧打印件-动-改1.15.SLDPRT", {"E81D1": 5.02})
        self.assertEqual(result["mirrored"], ["镜向张紧打印件-动-改1.15.SLDPRT"])

    def test_original_secondary_sketch_midpoints(self):
        from AssemblyReader import inspect

        name = "M3正方体.SLDPRT"
        actual = self.project.with_name(name)
        inspect(actual, self.dir / "inspect", None)
        mesh = self.dir / "inspect" / "0.mesh"
        meta = json.loads((mesh.parent / "result.json").read_bytes())
        n = meta["items"][0]["vertices"]
        coords = struct.iter_unpack("<3f", mesh.read_bytes()[: 12 * n])
        self.assertAlmostEqual(max(z for _, _, z in coords), 0.01, places=8)
        _, h, _ = self.edit(name, {"E81D1": 10.02, "EX71D2": 3.18}, False)
        for q in h:
            if q.get("circles"):
                self.assertAlmostEqual(q["circles"][0][3], 0.00159)
                if q["number"] != "71":
                    _, u, v, r = q["circles"][0]
                    self.assertAlmostEqual(math.hypot(u, v), 0.00501)
                    x, y, a, b = q["segments"][0]
                    self.assertAlmostEqual((x + a) / 2, u * 1000)
                    self.assertAlmostEqual((y + b) / 2, v * 1000)

    def test_housing_does_not_move_off_its_bolt_axes(self):
        with self.assertRaisesRegex(ValueError, "同心33"):
            self.edit("M3扁立方.SLDPRT", {"E81D1": 6.02})
        self.assertFalse((self.dir / "project").exists())
        _, _, result = self.edit("M3扁立方.SLDPRT", {"EX71D2": 3.18})
        self.assertIn("pitch装配.SLDASM", result["updated"])


if __name__ == "__main__":
    unittest.main()
