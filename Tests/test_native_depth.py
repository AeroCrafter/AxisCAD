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


@unittest.skipUnless(os.environ.get("AXIS_WINDOWS_WASHER"), "Supply the washer resaved in SOLIDWORKS 2024")
class ResavedRing(unittest.TestCase):
    def test_original_sketch_and_boss_round_trip(self):
        from NativeDimensions import discover
        from NativeFeatureReader import records

        source = Path(os.environ["AXIS_WINDOWS_WASHER"]).resolve()
        original = source.read_bytes()
        initial = nd.profile(original)
        self.assertTrue(initial.sw24)
        with tempfile.TemporaryDirectory() as root:
            part = source
            for i, (diameter, bore, height) in enumerate([(18, 9, 4), (18, 6, 18), (20, 6, 5), (16, 8, 3)]):
                target = Path(root) / f"Round-{i}.SLDPRT"
                before = part.read_bytes()
                sha = nd.digest(before)
                values = dict(diameter=diameter, bore=bore, height=height)
                job = dict(part=str(part), sourceSHA=sha, partSHA=sha, fields=values)
                with self.assertRaises(ValueError):
                    nd.save(part, target, dict(job, fields=dict(bore=1000)))
                self.assertFalse(target.exists())
                nd.save(part, target, job)
                after = target.read_bytes()
                self.assertEqual(part.read_bytes(), before)
                history = records([target])[str(target)]
                fields = discover(after, history)["fields"]
                self.assertEqual({f["key"]: f["mm"] for f in fields}, values)
                self.assertEqual([f["feature"] for f in fields], ["71", "71", "81"])
                self.assertAlmostEqual(nd.profile(after).summary(after)["volume"],
                                       math.pi / 4 * (diameter ** 2 - bore ** 2) * height)
                part = target
            self.assertEqual(nd.profile(after), initial)
            self.assertEqual(source.read_bytes(), original)
            a = nd.read_document_bytes(original).streams()
            b = nd.read_document_bytes(after).streams()
            # Unknown streams, including material, remain byte-identical.
            for key in a:
                if key not in {nd.BODY, nd.DISPLAY, nd.FEATURES, nd.LW, nd.CONFIG,
                               "Header2", nd.CONFIG + "-ModelHeader"}:
                    self.assertEqual(a[key], b[key], key)
            self.assertEqual(nd.read_partition(a[nd.BODY])[0], nd.read_partition(b[nd.BODY])[0])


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
