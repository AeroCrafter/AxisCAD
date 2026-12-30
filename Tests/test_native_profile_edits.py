"""Native profile and round trip tests. External fixtures are opt-in."""

import os
import sys
from pathlib import Path
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeDepth as nd
import NativeOriginal as orig
import NativeFeatureReader as fr
import NativeStrips
from NativeRecognition import LOCAL


class Strips(unittest.TestCase):
    def test_perimeter(self):
        for n in range(4, 13):
            edges = list(NativeStrips.topology(list(range(n))))
            for i in range(1, n):
                changed = list(NativeStrips.topology(NativeStrips.sequence(n, i)))
                self.assertEqual(len(changed), len(edges))
                for a, b in edges:
                    if b - a == 2 or b == 1 or a == n - 2:
                        self.assertIn((a, b), changed)


@unittest.skipUnless(os.getenv("AXIS_FEATURE_PROJECT"), "Optional native assembly")
class Profiles(unittest.TestCase):
    def save(self, name, fields):
        folder = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve().parent
        part = next(f for f in folder.iterdir() if f.name.casefold() == name.casefold() + ".sldprt")
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        out = Path(tmp.name) / part.name
        sig = nd.digest(part.read_bytes())
        result = nd.save(part, out, dict(sourceSHA=sig, partSHA=sig, part=str(part), fields=fields))
        hist = fr.records([out], wires=True)[str(out)]
        saved = orig.controls(out, out.read_bytes(), hist)["fields"]
        self.assertEqual(fields, {q["key"]: q["mm"] for q in saved})
        return part, out, hist, result

    def test_open_notch(self):
        part, out, hist, result = self.save(
            "NX保护上壳", {"EF90D1": 28.25, "EF90D2": 8.12, "EF103D1": 1.99}
        )
        self.assertFalse(result["sketchOnly"])
        self.assertNotEqual(
            orig.payload(part.read_bytes())[nd.BODY], orig.payload(out.read_bytes())[nd.BODY]
        )

    def test_unconsumed_profiles(self):
        for name, fields in [
            ("MT2042-6线5a-改1.15", {"EQ83width": 26.5, "EQ83height": 71.8}),
            ("灯条模块", {"EQ83D1": 5.12}),
        ]:
            with self.subTest(name=name):
                part, out, hist, result = self.save(name, fields)
                self.assertTrue(result["sketchOnly"])
                old, new = [nd.read_blocks(p.read_bytes()) for p in (part, out)]
                for key in (nd.BODY, LOCAL, nd.CONFIG, nd.DISPLAY):
                    self.assertEqual(nd.find_block(old, key).crc, nd.find_block(new, key).crc)
                self.assertNotEqual(
                    nd.find_block(old, nd.FEATURES).crc, nd.find_block(new, nd.FEATURES).crc
                )
                if name == "灯条模块":
                    self.assertEqual(len(hist[-1]["circles"]), 2)
                    for circle in hist[-1]["circles"]:
                        self.assertAlmostEqual(circle[-1] * 2000, 5.12)


if __name__ == "__main__":
    unittest.main()
