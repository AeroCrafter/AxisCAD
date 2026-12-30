"""Feature origin, shared-surface and multi-body write regressions."""

import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeBores as bores
import NativeDepth as nd
import NativeFeatureReader as features
import NativeOriginal as original


class OriginTests(unittest.TestCase):
    def test_ambiguous_sketch_consumer(self):
        source = original.Source(0, "", {}, {"53": {"61", "62"}, "54": {"71"}}, {})
        self.assertEqual(source.owner("54"), "71")
        with self.assertRaises(ValueError):
            source.owner("53")
        with self.assertRaises(ValueError):
            source.owner("missing")

    def test_old_trim_requires_shared_rim_axis_radius_and_surface_id(self):
        ref = "moFromSktEnt3IntSurfIdRep_c,115,7,-1,0, \n"
        data = bytes(336) + b"\xff\xfe\xff" + bytes([len(ref)]) + ref.encode("utf-16le")
        hole = bores.Hole(2, 0, 0.015, (), (0, 0, 0), (), None, surface=ref)

        def lookup(data, x, lo, r):
            box = nd.bounds((x - r, -r, lo), (x + r, r, 0.013))
            return bores.saved_wall(data, [(SimpleNamespace(end=0), box)], hole, 0.002)

        self.assertEqual(lookup(data, 0, 0, 0.002)[0][1].end, 0.013)
        self.assertFalse(lookup(data, 0.001, 0, 0.002))
        self.assertFalse(lookup(data, 0, 0.001, 0.002))
        self.assertFalse(lookup(data, 0, 0, 0.003))
        self.assertFalse(lookup(data[:-3], 0, 0, 0.002))


@unittest.skipUnless(os.environ.get("AXIS_FEATURE_PROJECT"), "Local project not configured")
class OwnedGeometry(unittest.TestCase):
    def setUp(self):
        self.top = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve()
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dest = Path(temp.name) / "rebuild"

    def edit(self, name, values):
        part = self.top.with_name(name)
        raw = part.read_bytes()
        sig = nd.digest(self.top.read_bytes())
        result = nd.save(
            self.top, self.dest, dict(part=str(part), sourceSHA=sig, partSHA=nd.digest(raw), fields=values)
        )
        after = self.dest / name
        updated = after.read_bytes()
        self.assertEqual(nd.digest(updated), result["sha"])
        self.assertNotEqual(raw, updated)
        self.assertEqual(part.read_bytes(), raw)
        self.assertEqual(nd.digest(self.top.read_bytes()), sig)
        self.assertIn(self.top.name, result["updated"])
        history = features.records([after])[str(after)]
        read = original.candidates(
            original.payload(updated), history, original.provenance(after)[0], verify=False
        )
        for key, value in values.items():
            self.assertAlmostEqual(read[key].cut.param["mm"], value)
        return result, read

    def test_later_sketch_keeps_revolved_dimensions(self):
        part = self.top.with_name("交龙拨盘安装座.SLDPRT")
        rows = features.records([part])[str(part)]
        shape = bores.find(part.read_bytes(), rows)
        self.assertEqual({cut.param["key"] for cut in shape.cuts}, {"C71D3", "C71D4", "C71D8", "C156D2"})

    def test_split_walls_and_display_revisions(self):
        saved, options = self.edit("弹路夹紧打印件.SLDPRT", {"N104D2": 3.28})
        self.assertEqual(len(options["N104D2"].faces), 4)
        self.assertEqual(len(options["N104D2"].bodies), 2)
        self.assertIn("交改拨盘装配.SLDASM", saved["updated"])

    def test_separated_faces_on_one_cylinder(self):
        _, options = self.edit("电机梁嵌件.SLDPRT", {"N95D3": 3.28})
        cut = options["N95D3"].cut
        self.assertEqual(len(cut.holes), 8)
        self.assertEqual(sum(len(h.offsets) for h in cut.holes), 4 + 16)

    def test_hidden_body_mirrored_with_source(self):
        saved, options = self.edit("大腿-改1.15.SLDPRT", {"N119D2": 7.98, "N386D1": 7.48})
        self.assertEqual(len(options["N386D1"].faces), 8)
        self.assertIn("镜向大腿-改1.15.SLDPRT", saved["mirrored"])


if __name__ == "__main__":
    unittest.main()
