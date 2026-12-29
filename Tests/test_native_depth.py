"""Native part and in-place assembly record round trips, with optional local CAD fixtures."""

import math
import os
import struct
import sys
import tempfile
import unittest
from pathlib import Path

RES = Path(__file__).resolve().parents[1] / "Resources"
sys.path.insert(0, str(RES))
import NativeDepth as nd
from sldprt.blocks import find_block, read_blocks


class Geometry(unittest.TestCase):
    def test_ring_mass_and_inertia(self):
        shape = nd.Round(0.002, 0.006, 0.004, ())
        z, volume, area, mass, ix, iy, iz = shape.mass(0.002, 8000)
        self.assertAlmostEqual(z, 0.001)
        self.assertAlmostEqual(volume * 1e9, math.pi * 40)
        self.assertAlmostEqual(area * 1e6, math.pi * 80)
        self.assertAlmostEqual(mass * 1e6, math.pi * 320)
        self.assertEqual(ix, iy)
        self.assertAlmostEqual(iz * 1e12, mass * 26e6)

    def test_concentric_plate_with_eight_through_holes(self):
        holes = tuple(
            (0.015 * math.sin(k * math.pi / 4), 0.015 * math.cos(k * math.pi / 4), 0.0016) for k in range(8)
        )
        plate = nd.Round(0.002, 0.019, 0.012, (), holes)
        self.assertEqual(plate.faces, 12)
        self.assertAlmostEqual(
            plate.mass(0.0025, 2000)[1] * 1e9, math.pi * (19**2 - 12**2 - 8 * 1.6**2) * 2.5
        )

    def test_unrecognized_file_and_nonpositive_dimensions(self):
        shape = nd.Round(0.002, 0.006, 0.004, ())
        for value in (math.nan, math.inf, 0, -0.002, 0.002):
            with self.assertRaises(ValueError):
                nd.edit_part(b"", shape, value)
        with self.assertRaises(ValueError):
            nd.profile(b"unrecognized part")
        with self.assertRaises(ValueError):
            nd.redraw(b"", shape, 0.002, 0.003)

    def test_references_stay_in_project(self):
        xml = nd.ET.fromstring(
            r'<swSolidWorks><swHeader><swFile id="2" swPath="C:\folder\P.SLDPRT"/>'
            '<swFile id="3" swPath="../../other.SLDASM"/></swHeader></swSolidWorks>'
        )
        self.assertEqual(nd.tree_files(xml), {"2": "p.sldprt", "3": "other.sldasm"})


@unittest.skipUnless(os.environ.get("AXIS_DEPTH_PART"), "Supply a local blind round extrusion")
class OriginalDocuments(unittest.TestCase):
    def setUp(self):
        self.part = Path(os.environ["AXIS_DEPTH_PART"]).resolve()
        self.before = self.part.read_bytes()
        self.shape = nd.profile(self.before)
        self.mm = self.shape.height * 1250
        self.job = {
            "part": str(self.part),
            "mm": self.mm,
            "partSHA": nd.digest(self.before),
            "sourceSHA": nd.digest(self.before),
        }

    def test_standalone_and_reedit(self):
        with tempfile.TemporaryDirectory() as td:
            target = Path(td) / "edited.SLDPRT"
            with self.assertRaises(ValueError):
                nd.save(self.part, target, dict(self.job, partSHA="stale"))
            self.assertFalse(target.exists())
            nd.save(self.part, target, self.job)
            after = target.read_bytes()
            verified = nd.profile(after)
            self.assertAlmostEqual(verified.height * 1000, self.mm)
            self.assertEqual(self.shape.inner, verified.inner)
            self.assertEqual(self.shape.radius, verified.radius)
            self.assertEqual(nd.profile(nd.edit_part(after, verified, self.shape.height)), self.shape)
            with self.assertRaises(ValueError):
                nd.save(self.part, target, self.job)
            self.assertEqual(target.read_bytes(), after)
            self.assertEqual(self.part.read_bytes(), self.before)

    def test_checksum_mismatch_stops_write(self):
        changed = bytearray(self.before)
        block = find_block(read_blocks(self.before), nd.FEATURES)
        struct.pack_into("<I", changed, block.offset + 10, 1)
        with self.assertRaises(ValueError):
            nd.profile(bytes(changed))

    @unittest.skipUnless(os.environ.get("AXIS_DEPTH_PROJECT"), "Supply the referencing assembly")
    def test_nested_project(self):
        original = Path(os.environ["AXIS_DEPTH_PROJECT"]).resolve()
        before = original.read_bytes()
        job = dict(self.job, sourceSHA=nd.digest(before))
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / "assembly"
            result = nd.save(original, out, job)
            self.assertIn(original.name, result["updated"])
            self.assertEqual(original.read_bytes(), before)
            self.assertEqual(self.part.read_bytes(), self.before)
            for copy in out.iterdir():
                self.assertIn(copy.suffix.casefold(), (".sldasm", ".sldprt"))
                old = (original.parent / copy.name).read_bytes()
                new = copy.read_bytes()
                if copy.name == self.part.name:
                    self.assertAlmostEqual(nd.profile(new).height * 1000, self.mm)
                elif copy.name in result["updated"]:
                    a, b = read_blocks(old), read_blocks(new)
                    self.assertEqual([x.name for x in a], [x.name for x in b])
                    self.assertEqual(
                        {x.name for x, y in zip(a, b) if x.raw() != y.raw()}, {nd.TREE, nd.DISPLAY}
                    )
                    self.assertEqual(
                        [
                            e.attrib
                            for e in nd.ET.fromstring(nd.tree_bytes(a)).iter()
                            if e.tag.endswith("swReference")
                        ],
                        [
                            e.attrib
                            for e in nd.ET.fromstring(nd.tree_bytes(b)).iter()
                            if e.tag.endswith("swReference")
                        ],
                    )
                else:
                    self.assertEqual(old, new)


if __name__ == "__main__":
    unittest.main()
