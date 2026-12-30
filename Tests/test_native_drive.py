"""Mechanical drive regressions. Optional tests operate on the local UZ-05 project."""

import math
import os
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeDepth as nd
import NativeDrive as drive
import NativeMateGraph as graph
import NativeStreams as archive
import SWMotion as motion
from sldprt.blocks import read_blocks

identity = (1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 2.0, 3.0, 1.0)


class DriveTests(unittest.TestCase):
    def test_arbitrary_frame_rotation(self):
        spin = drive.Spin((0, 0, 1), (1, 1, 0), -0.5)
        rotated = spin.pose(identity, math.pi)
        self.assertTrue(
            motion.close(rotated, (0.0, -1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 2.0, 1.0, 3.0, 1.0))
        )
        self.assertTrue(motion.close(spin.pose(rotated, -math.pi), identity))
        self.assertAlmostEqual(math.dist(identity[9:12], spin.pivot), math.dist(rotated[9:12], spin.pivot))

    def test_frame_lookup_preserves_duplicates(self):
        field = struct.pack("<13d", *identity)
        data = b"abcd" + field + field + b"123"
        lookup = drive.frame_index(data)
        self.assertEqual(lookup(identity), [4, 108])
        self.assertFalse(lookup((*identity[:10], 1.0, 3.0, 1.0)))

    def test_primary_axis_and_eccentric_constraint(self):
        spin = drive.Spin((0, 0, 1), (0, 0, 0), 1)
        joint = graph.Joint(
            ["1", "bearing", "concentric"], 0, 0, ("a", "b"), [(0, 0, 0.002)], [(0, 0, 1)], [], "verified"
        )
        self.assertFalse(drive.rigid_neighbour(joint, 0, spin))
        joint.points = [(0.002, 0, 0)]
        self.assertTrue(drive.rigid_neighbour(joint, 0, spin))
        joint.row[2] = "coincident"
        self.assertFalse(drive.rigid_neighbour(joint, 0, spin))
        joint.axes = [(1, 0, 0)]
        self.assertTrue(drive.rigid_neighbour(joint, 0, spin))


@unittest.skipUnless(os.getenv("AXIS_FEATURE_PROJECT"), "Local project not configured")
class DriveFixture(unittest.TestCase):
    def setUp(self):
        self.top = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve()
        self.gear = self.top.with_name("UZ GEAR v3-open.SLDASM")
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.dest = Path(self.temp.name) / "copy"
        self.job = dict(
            sourceSHA=nd.digest(self.top.read_bytes()),
            owner=self.gear.name,
            ownerSHA=nd.digest(self.gear.read_bytes()),
            driver="太阳轮-open-1",
            degrees=120,
        )

    def test_larger_native_stream_preserves_neighbours(self):
        raw = self.gear.read_bytes()
        tree = nd.tree_bytes(read_blocks(raw))
        extra = os.urandom(20480).hex().encode()
        result = archive.pack(raw, {nd.TREE: tree + extra})
        self.assertGreater(len(result), len(raw))
        self.assertEqual(nd.tree_bytes(read_blocks(result)), tree + extra)
        for a, b in zip(read_blocks(raw), read_blocks(result), strict=True):
            self.assertEqual(a.name, b.name)
            if a.name != nd.TREE:
                self.assertEqual(a.raw(), b.raw())

    def test_native_drive_and_inverse(self):
        result = drive.save(self.top, self.dest, self.job)
        self.assertEqual(result["instances"], 48)
        self.assertEqual(result["constraints"], 45)
        self.assertEqual(len(result["updated"]), 3)
        self.assertEqual(len(result["turns"]), 24)
        self.assertAlmostEqual(result["turns"]["大行星轮-open-3"], -120 * 15 / 41)
        self.assertAlmostEqual(result["turns"]["小行星轮-open-1"], -120 * 15 / 41)
        self.assertAlmostEqual(result["turns"]["齿圈-open-1"], -120 * 15 / 41 * 10 / 51)

        def poses(p):
            return {
                k: motion.transform(r)
                for k, r in motion.references(nd.tree_bytes(read_blocks(p.read_bytes()))).items()
            }

        before = poses(self.gear)
        after = poses(self.dest / self.gear.name)
        self.assertEqual(sum(not motion.close(before[n], after[n]) for n in before), 24)
        copy = self.dest / self.top.name
        inverse = dict(
            self.job,
            sourceSHA=nd.digest(copy.read_bytes()),
            ownerSHA=nd.digest((self.dest / self.gear.name).read_bytes()),
            degrees=-120,
        )
        restored = self.dest.with_name("back")
        drive.save(copy, restored, inverse)
        back = poses(restored / self.gear.name)
        self.assertTrue(all(motion.close(before[n], back[n]) for n in before))
        self.assertEqual(nd.digest(self.top.read_bytes()), self.job["sourceSHA"])

    def test_move_and_rebuild_as_one_edit(self):
        part = self.top.with_name("小行星轮-open.SLDPRT")
        job = dict(
            part=str(part),
            partSHA=nd.digest(part.read_bytes()),
            sourceSHA=self.job["sourceSHA"],
            fields={"I19": 4.01},
            drive=self.job,
        )
        report = nd.save(self.top, self.dest, job)
        self.assertEqual(report["drive"]["instances"], 48)
        self.assertEqual(report["sha"], nd.digest((self.dest / part.name).read_bytes()))
        self.assertNotEqual(report["sha"], job["partSHA"])

    def test_reject_invalid_and_stale_jobs(self):
        for diff in (
            dict(degrees=float("nan")),
            dict(degrees=0),
            dict(ownerSHA="changed"),
            dict(owner="../p.SLDASM"),
        ):
            with self.assertRaises(ValueError):
                drive.save(self.top, self.dest, dict(self.job, **diff))
            self.assertFalse(self.dest.exists())
        self.dest.mkdir()
        with self.assertRaises(ValueError):
            drive.save(self.top, self.dest, self.job)
        self.assertTrue(self.dest.is_dir())
