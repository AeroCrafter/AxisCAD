"""Keep native sketch identities and references when names are ambiguous."""

import math
import os
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeFeatureReader as reader


class SketchIndex(unittest.TestCase):
    def test_text_preserves_number_of_following_circle(self):
        data = """file\tb
configuration\t0\tpart
feature\t57\tSketch\tmoProfileFeature_c\tactive
curve\t57\t-\ttext\t0 0\tAxle
curve\t57\t-\tcircle\t0 0\t0.005
sketch dimension\t57\tdiameter\tdriving\tcurve 1\tD1\t0.010\tm\tdiameter"""
        entry = reader.parse(data, wires=True)["b"][0]
        self.assertEqual(entry["texts"], [dict(index=0, value="Axle")])
        self.assertEqual(entry["curves"], 2)
        self.assertEqual(entry["circles"], [(1, 0, 0, 0.005)])
        self.assertEqual(entry["segmentIDs"], [1])
        self.assertEqual(entry["dimensions"][0]["reference"], "curve 1")


@unittest.skipUnless(os.environ.get("AXIS_FEATURE_PROJECT"), "Optional native robot assembly")
class RealSketches(unittest.TestCase):
    def test_large_part_profiles_and_round_dimensions(self):
        folder = Path(os.environ["AXIS_FEATURE_PROJECT"]).parent
        counts = {
            "底盘骨架-final.SLDPRT": 139,
            "云台设备舱.SLDPRT": 109,
            "鹅颈弹路-final.SLDPRT": 76,
            "交龙拨盘安装座.SLDPRT": 3,
        }
        paths = [folder / k for k in counts]
        saved = reader.records(paths, wires=True)
        checked = 0
        for path, minimum in zip(paths, counts.values(), strict=True):
            rows = saved[str(path)]
            self.assertGreaterEqual(sum(bool(q.get("curves")) for q in rows), minimum)
            for q in rows:
                if not q.get("curves"):
                    continue
                self.assertIn("plane", q)
                self.assertNotIn("partial", q)
                self.assertEqual(
                    q["curves"],
                    len(q.get("segments", [])) + len(q.get("splines", [])) + len(q.get("texts", [])),
                )
                segments = dict(zip(q.get("segmentIDs", []), q.get("segments", []), strict=True))
                if "texts" in q:
                    self.assertFalse(set(segments).intersection(a["index"] for a in q["texts"]))
                for d in q["dimensions"]:
                    if not d.get("reference") or d.get("kind") not in ("diameter", "radius"):
                        continue
                    edge = segments[int(d["reference"].split()[-1])]
                    self.assertEqual(len(edge), 7)
                    size = math.dist(edge[:2], edge[4:6]) * (2 if d["kind"] == "diameter" else 1)
                    self.assertAlmostEqual(size, d["value"] * 1000, places=6)
                    checked += 1
        self.assertGreaterEqual(checked, 341)


if __name__ == "__main__":
    unittest.main()
