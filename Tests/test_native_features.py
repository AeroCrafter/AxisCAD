"""Native feature round trips. Model-dependent cases run only with local fixtures."""

import os
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

RES = Path(__file__).resolve().parents[1] / "Resources"
sys.path.insert(0, str(RES))
import NativeDepth as nd
import NativeDimensions as dims
import NativeFeatureReader as reader
import NativeSolve as solver
import SWMotion as motion
from NativeParameters import table
from sldprt.blocks import SIGNATURE, _unswap


class NativeFeatureTests(unittest.TestCase):
    def test_unicode_embedded_part(self):
        payload = b"native"
        key = _unswap("ImportedComp/零件.SLDPRT".encode())
        data = zlib.compress(payload, 9, wbits=-15)
        raw = (
            SIGNATURE
            + struct.pack("<5I", 1, zlib.crc32(payload), len(data), len(payload), len(key))
            + key
            + data
        )
        self.assertEqual(nd.unpack(reader.embedded_parts(raw)["零件.sldprt"], 64), payload)
        self.assertEqual(reader.embedded_parts(raw[:-1]), {})
        self.assertEqual(reader.embedded_parts(raw + raw), {})

    def test_tree_identity_and_dimension_roles(self):
        text = (
            "file\tp\nconfiguration\t0\tDefault\n"
            "feature\t11\tS\tmoProfileFeature_c\tactive\n"
            "curve\t11\t-\tcircle\t0 0\t0.002\n"
            "sketch dimension\t11\tdiameter\tdriving\tcurve 0\tD1\t0.004\tm\n"
            "feature\t15\tF\tFillet_c\tactive\n"
            "dimension\t15\tD1\t0.001\tm\tradius\n"
        )
        a, b = reader.parse(text)["p"]
        self.assertEqual(a["dimensions"][0]["role"], "driving")
        self.assertEqual(a["dimensions"][0]["value"], 0.004)
        self.assertEqual(b["dimensions"][0]["value"], 0.001)
        self.assertNotEqual(a["number"], b["number"])

    def test_constraint_rank_and_conflict(self):
        a = ((0, 0, 1), 0.002, "plane")
        b = ((0, 1, 0), -0.0002, "axis")
        c = ((0, 0, -1), -0.002, "parallel")
        self.assertEqual(solver.translation([a, b, c]), (0, -0.0002, 0.002))
        self.assertEqual(solver.translation([]), solver.ZERO)
        with self.assertRaisesRegex(ValueError, "incompatible"):
            solver.translation([a, b, ((0, 0, 1), 0.003, "incompatible")])

    def test_original_missing_radius_anchor_is_preserved(self):
        from types import SimpleNamespace
        from unittest.mock import patch
        raw = bytearray(500)
        struct.pack_into("<6f", raw, 0, 0.002, 0, 0, 0.002, 0, 0.01)
        struct.pack_into("<10d", raw, 92, *nd.bounds((-0.002, -0.002, 0), (0.002, 0.002, 0.01)))
        record = SimpleNamespace(descriptors={1: (0, 2)}, end=80)
        old, new = nd.Round(0.01, 0.002, 0, ()), nd.Round(0.01, 0.003, 0, ())
        with patch.object(nd, "iter_tables", return_value=[record] * 3):
            for marker, expected in ((1.3e-6, 1.3e-6), (0.002, 0.003)):
                struct.pack_into("<d", raw, 360, marker)
                output = nd.redraw(bytes(raw), new, 0.01, 0.01, old)
                self.assertEqual(nd.doubles(output, 360, 1)[0], expected)

    def test_cached_face_identity(self):
        import NativeBores as bores

        a = nd.bounds((0, 0, 0), (1, 1, 1))
        b = nd.bounds((0, 0, 0), (1, 0, 1))
        self.assertEqual(bores.signature([a, b]), bores.signature([b, a]))
        self.assertNotEqual(bores.signature([a, b]), bores.signature([a, a]))
        self.assertNotEqual(bores.signature([a, b]), bores.signature([a, b, b]))

    def test_invalid_or_intersecting_holes(self):
        dims.Plate(0.012, 0.025, 0.00215, 0.0015).validate()
        for args in [
            (0.001, 0.025, 0.00215, 0.0015),
            (0.012, 0.003, 0.002, 0.001),
            (0.012, 0.025, 0.003, 0.006),
        ]:
            with self.assertRaises(ValueError):
                dims.Plate(*args).validate()


@unittest.skipUnless(os.environ.get("AXIS_FEATURE_PROJECT"), "Supply a local native assembly")
class SavedAssembly(unittest.TestCase):
    def setUp(self):
        self.source = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve()
        self.part = self.source.parent / os.environ["AXIS_FEATURE_MEMBER"]
        self.original = nd.digest(self.source.read_bytes())
        self.member = nd.digest(self.part.read_bytes())
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.target = Path(self.temporary.name) / "output"

    def save(self, **fields):
        return nd.save(
            self.source,
            self.target,
            {"sourceSHA": self.original, "part": str(self.part), "partSHA": self.member, "fields": fields},
        )

    def tearDown(self):
        self.assertEqual(nd.digest(self.source.read_bytes()), self.original)
        self.assertEqual(nd.digest(self.part.read_bytes()), self.member)

    def test_incompatible_pitch_is_atomic(self):
        with self.assertRaisesRegex(ValueError, "冲突"):
            self.save(pitch=24.5)
        self.assertEqual(list(self.target.parent.iterdir()), [])

    def test_holes_fillet_and_coincident_concentric_mates(self):
        result = self.save(top=11.5, hole=4.5, fillet=2)
        self.assertEqual(len(result["solved"]), 2)
        copy = self.target / self.part.name
        shape = dims.plate(copy.read_bytes())
        self.assertEqual((shape.fillet, shape.radius, shape.top), (0.002, 0.00225, 0.0115))
        self.assertEqual(len(result["updated"]), 3)
        self.assertEqual(sum(len(row["mates"]) for row in result["solved"]), 6)
        for row in result["solved"]:
            self.assertEqual(row["shiftMM"], [0, 0.5, 0])
        self.assertFalse(any(p.suffix.lower() not in (".sldasm", ".sldprt") for p in self.target.iterdir()))
        for name in result["updated"]:
            before, after = self.source.parent / name, self.target / name
            self.assertEqual(table(before, True), table(after, True))
            a = nd.tree_bytes(nd.read_blocks(before.read_bytes()))
            b = nd.tree_bytes(nd.read_blocks(after.read_bytes()))
            refs = motion.references(a)
            for k, r in motion.references(b).items():
                if k.startswith(self.part.stem + "-"):
                    self.assertAlmostEqual(motion.transform(r)[10] - motion.transform(refs[k])[10], 0.0005)
                else:
                    self.assertEqual(refs[k].get("swTransform"), r.get("swTransform"))

    def test_saved_history_and_duplicate_target(self):
        raw = self.part.read_bytes()
        _, _, edited, history = dims.change(self.part, raw, {"top": 11.5, "fillet": 2.0, "hole": 4.5})
        copy = self.target.with_suffix(".SLDPRT")
        copy.write_bytes(edited)
        dims.check_tree(copy, history)
        _, _, restored, tree = dims.change(copy, edited, {"top": 12, "fillet": 1.5, "hole": 4.3})
        check = self.target.with_name("restored.SLDPRT")
        check.write_bytes(restored)
        dims.check_tree(check, tree)
        self.assertEqual(dims.plate(restored), dims.plate(raw))
        self.target.mkdir()
        with self.assertRaisesRegex(ValueError, "已存在"):
            self.save(top=11.5)
        self.assertEqual(list(self.target.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
