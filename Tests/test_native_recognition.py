"""Geometry and file regressions for the optional local robot project."""

import math
import os
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeDepth as nd
import NativeDimensions as dims
import NativeFeatureReader as feature
import NativeGeometry as geom
import NativeGears as gears
import NativeImported as imported
import NativeMateGraph as mates
import NativeRecognition as recognition


class ProfileTests(unittest.TestCase):
    def test_gear_increments_preserve_original_phase(self):
        self.assertAlmostEqual(gears.rotation((15, 41, -1), 360), -5400 / 41)
        self.assertAlmostEqual(gears.rotation((51, 10, 1), 360), 1836)
        self.assertAlmostEqual(gears.rotation((15, 41, -1), 0), 0)
        a = (1, 0, 0, 0, 1, 0, 0, 0, 1, 1, 2, 3)
        b = (0, 1, 0, -1, 0, 0, 0, 0, 1, 1, 2, 3)
        self.assertAlmostEqual(gears.angle(a, b, (0, 0, 1)), math.pi / 2)
        with self.assertRaises(ValueError):
            gears.angle(a, b[:-1] + (4,), (0, 0, 1))

    def test_circle_and_arc_area(self):
        self.assertAlmostEqual(recognition.signed_area([[3, 4, 3, 4, 3, 2, 0]]), 4 * math.pi)
        self.assertAlmostEqual(recognition.signed_area([[2, 0, -2, 0, 0, 0, 1], [-2, 0, 2, 0]]), -2 * math.pi)
        self.assertAlmostEqual(recognition.signed_area([[0, 0, 2, 0], [2, 0, 2, 4], [2, 4, 0, 0]]), 4)

    def test_planar_projection(self):
        _, project, basis = recognition.frame(dict(normal=[0, 1, 0], x_axis=[0, 0, 1], pvec=[0.003, 0.01, 0]))
        self.assertEqual(basis, [3, 10, 0, 0, 0, 1, 1, 0, 0])
        self.assertEqual(project([0, 0.01, 0.012]), [12, -3])
        with self.assertRaises(ValueError):
            project([0, 0.1, 0.012])

    def test_local_body_chunk_boundaries(self):
        src = b"PS sample"
        data = zlib.compress(src)
        size = 32 + len(data)
        body = struct.pack("<I16xII", size, len(src), len(data)) + data + bytes(4)
        self.assertEqual(
            list(geom.bodies(b"..." + body + body)), [(3, 3 + size, src), (3 + size, 3 + size * 2, src)]
        )
        self.assertEqual(list(geom.bodies(body[:-1])), [])
        with self.assertRaises(ValueError):
            geom.transmit(body[:20] + struct.pack("<I", 1) + body[24:], 0)

    def test_nested_component_suppression(self):
        tree = (
            {
                "root": [{"swName": "a", "swReferenceNumber": "1", "swModelRef": "sub"}],
                "sub": [{"swName": "b", "swReferenceNumber": "5", "swSuppressed": "YES"}],
            },
            "root",
        )
        self.assertTrue(mates.compressed(tree, "a-1/b-5"))
        self.assertFalse(mates.compressed(tree, "a-1/b-6"))
        self.assertFalse(mates.compressed(tree, "a-1"))


@unittest.skipUnless(os.environ.get("AXIS_FEATURE_PROJECT"), "Local project not configured")
class ProjectTests(unittest.TestCase):
    def setUp(self):
        self.source = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve()
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.dest = Path(self.temp.name) / "project"

    def test_recover_imported_and_save(self):
        part = self.source.with_name("八爪拨盘平面盘体-5.9.SLDPRT")
        before = part.read_bytes()
        job = dict(component=part.name.casefold(), sourceSHA=nd.digest(self.source.read_bytes()))
        result = recognition.recognize(self.source, job)
        face = result["profiles"][0]
        self.assertEqual(face["loops"], 18)
        self.assertIsNotNone(face["depth"])
        self.assertFalse(face["skipped"])
        job.update(fields={"I1666": 2.98}, part=str(part), partSHA=nd.digest(before))
        save = nd.save(self.source, self.dest, job)
        self.assertEqual(
            save["mateInfo"],
            dict(
                verified=740,
                suppressed=53,
                inactive=104,
                ratio=2,
                offset=0,
                unsupported=0,
                folders=2,
                documents=21,
            ),
        )
        self.assertEqual([q["teeth"] for q in save["gearChecks"]], [(15, 41, -1), (51, 10, 1)])
        self.assertTrue(all(q["driven"] == 0 for q in save["gearChecks"]))
        edited = (self.dest / part.name).read_bytes()
        self.assertEqual(before, part.read_bytes())
        self.assertNotEqual(edited, before)
        self.assertEqual(imported.read(edited)[nd.LW], imported.read(before)[nd.LW])
        self.assertAlmostEqual(imported.recognize(edited).axes[0].radius * 2000, 2.98)

        def feature_data(raw):
            return nd.unpack(nd.find_block(nd.read_blocks(raw), nd.FEATURES), 64 * 1024**2)

        self.assertEqual(feature_data(edited), feature_data(before))
        with self.assertRaises(ValueError):
            imported.change(before, {"I0": 2.98})
        with self.assertRaises(ValueError):
            recognition.recognize(self.source, dict(job, sourceSHA="old"))

    def test_original_equal_groups_stay_distinct(self):
        part = self.source.with_name("电管7孔转接件.SLDPRT")
        dest = self.dest.with_suffix(".SLDPRT")
        raw = part.read_bytes()
        before, after, data, history = dims.change(part, raw, {"C71D3": 2.48, "C103D1": 2.51})
        self.assertEqual([len(x.holes) for x in before.cuts], [4, 3])
        dest.write_bytes(data)
        dims.check_tree(dest, history)
        import NativeBores

        back = NativeBores.find(data, feature.records([dest])[str(dest)])
        for a, b in zip(after.cuts, back.cuts, strict=True):
            self.assertAlmostEqual(a.radius, b.radius)
            self.assertEqual(len(a.holes), len(b.holes))
        self.assertEqual(part.read_bytes(), raw)

    def test_nested_reference_with_no_local_mesh(self):
        part = self.source.with_name("团购摩擦轮.SLDPRT")
        result = nd.save(
            self.source,
            self.dest,
            dict(
                sourceSHA=nd.digest(self.source.read_bytes()),
                part=str(part),
                partSHA=nd.digest(part.read_bytes()),
                fields={"C71D1": 42.08},
            ),
        )
        self.assertIn("步兵3508发射装配.SLDASM", result["updated"])
        self.assertNotIn("pitch装配.SLDASM", result["updated"])
        self.assertEqual(
            (self.dest / "pitch装配.SLDASM").read_bytes(),
            self.source.with_name("pitch装配.SLDASM").read_bytes(),
        )

    def test_stale_bore_location_stops_project_save(self):
        part = self.source.with_name("电池盖板.SLDPRT")
        with self.assertRaisesRegex(ValueError, "装配孔壁"):
            nd.save(
                self.source,
                self.dest,
                dict(
                    sourceSHA=nd.digest(self.source.read_bytes()),
                    part=str(part),
                    partSHA=nd.digest(part.read_bytes()),
                    fields={"C71D2": 3.18},
                ),
            )
        self.assertFalse(self.dest.exists())

    def test_inactive_neighbour_does_not_freeze_a_linkage(self):
        part = self.source.with_name("垫片5-8-1.SLDPRT")
        report = nd.save(
            self.source,
            self.dest,
            dict(
                sourceSHA=nd.digest(self.source.read_bytes()),
                part=str(part),
                partSHA=nd.digest(part.read_bytes()),
                fields={"height": 1.1},
            ),
        )
        self.assertEqual(sum(len(row["mates"]) for row in report["solved"]), 24)
        self.assertEqual(sum(any(row["shiftMM"]) for row in report["solved"]), 8)
        self.assertEqual(len(report["gearChecks"]), 2)

    def test_revolved_shoulder_and_original_sketch(self):
        part = self.source.with_name("内六角杯头M4-10.SLDPRT")
        dest = self.dest.with_suffix(".SLDPRT")
        raw = part.read_bytes()
        _, _, edited, tree = dims.change(part, raw, {"C71D4": 3.98})
        dest.write_bytes(edited)
        dims.check_tree(dest, tree)
        original = feature.records([part], wires=True)[str(part)]
        updated = feature.records([dest], wires=True)[str(dest)]
        self.assertEqual([f["number"] for f in original], [f["number"] for f in updated])

        def profile(data):
            return next(f for f in data if f["number"] == "71")

        self.assertNotEqual(profile(original)["segments"], profile(updated)["segments"])
        self.assertEqual(profile(updated)["curves"], len(profile(updated)["guides"]))
        self.assertEqual(part.read_bytes(), raw)


if __name__ == "__main__":
    unittest.main()
