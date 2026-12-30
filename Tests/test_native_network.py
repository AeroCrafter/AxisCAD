"""Constraints, provenance and optional assembly regression tests on user-owned fixtures."""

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
import NativeDimensions as dims
import NativeLinks as links
import NativeMateGraph as graph
from NativeParameters import table


class NetworkTests(unittest.TestCase):
    def test_transitive_constraints(self):
        a, b, c = ("a", 0), ("b", 0), ("c", 0)
        rows = [({a: 1, b: -1}, 0, "ab"), ({c: 1, b: -1}, 0.001, "bc"), ({a: 1}, 0.0005, "base")]
        for order in [rows, rows[::-1]]:
            v = graph.sparse_solve(order, {"a": 0, "b": 1, "c": 2})
            self.assertAlmostEqual(v["b"][0], 0.0005)
            self.assertAlmostEqual(v["c"][0], 0.0015)
            self.assertEqual(v["a"][1:], (0, 0))
        with self.assertRaisesRegex(ValueError, "conflict"):
            graph.sparse_solve(rows + [({b: 1}, 0.0007, "conflict")], {"a": 0, "b": 1, "c": 2})

    def test_no_false_profile_from_origin(self):
        def token(name):
            return struct.pack("<IH", 0x1FFFF, len(name)) + name

        data = token(b"moOriginProfileFeature_c") + token(b"sgSketch") + token(b"sgPointHandle")
        self.assertNotIn("moProfileFeature_c", links.declarations(data))
        self.assertIn("moProfileFeature_c", links.declarations(data + token(b"moProfileFeature_c")))
        self.assertFalse(links.declarations(token(b"moProfileFeature_c")[:-1]))

    def test_mate_dimensions_and_suppression(self):
        def side(index, pos):
            return struct.pack("<5I44x6d", 21, 11 + index, index, 1, 14000, *pos, 0, 0, 1)

        raw = side(0, (0, 0, 0)) + side(1, (0, 0, 0.004))

        def joint(k, d="", state="active"):
            return graph.decode(raw, ["21", "D", k, d, state, "a/", "b/"], 0, len(raw))

        self.assertEqual(joint("concentric").status, "verified")
        self.assertEqual(joint("coincident").status, "offset")
        self.assertEqual(joint("distance", "0.004").status, "verified")
        self.assertEqual(joint("distance", "0.005").status, "offset")
        self.assertEqual(joint("parallel").status, "verified")
        self.assertEqual(joint("coincident", "", "suppressed").status, "suppressed")
        self.assertEqual(joint("gear").status, "unsupported")

    def test_compact_translation_requires_identity(self):
        t = (0.1, 0.2, 0.3, 1)
        data = b"\x00\x00\x01\x00" + struct.pack("<4d", *t) + bytes(4)
        pose = (1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0) + t
        self.assertEqual(graph.position_offsets(data, pose, nd.CONFIG), [4])
        rotated = (0.0, 1.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 1.0) + t
        self.assertEqual(graph.position_offsets(data, rotated, nd.CONFIG), [])


@unittest.skipUnless(os.environ.get("AXIS_FEATURE_PROJECT"), "Local project not configured")
class RebuildTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve()
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.dest = Path(self.temp.name) / "project"

    def save(self, member, values):
        part = self.root.with_name(member + ".SLDPRT")
        source = nd.digest(self.root.read_bytes())
        original = nd.digest(part.read_bytes())
        report = nd.save(
            self.root,
            self.dest,
            {"sourceSHA": source, "part": str(part), "partSHA": original, "fields": values},
        )
        self.assertEqual(source, nd.digest(self.root.read_bytes()))
        self.assertEqual(original, nd.digest(part.read_bytes()))
        self.assertEqual(len(list(self.dest.iterdir())), 186)
        self.assertTrue(all(p.suffix.lower() in (".sldprt", ".sldasm") for p in self.dest.iterdir()))
        status = report["mateInfo"]
        self.assertEqual(status["documents"], 21)
        self.assertEqual(status["folders"], 2)
        self.assertEqual(
            sum(
                status[key]
                for key in ["verified", "offset", "unsupported", "suppressed", "inactive", "ratio"]
            ),
            899,
        )
        return report

    def test_seven_member_motion_and_reopen(self):
        report = self.save("垫片 8-12-0.5-改1.15", {"height": 0.6})
        shifts = [q for q in report["solved"] if any(q["shiftMM"])]
        self.assertEqual(len(shifts), 7)
        self.assertEqual(sum("连杆" in q["name"] for q in shifts), 2)
        self.assertEqual(sum("螺栓" in q["name"] for q in shifts), 4)
        self.assertEqual(sum(len(q["mates"]) for q in report["solved"]), 23)
        self.assertEqual(
            table(self.root.with_name("底盘总装.SLDASM"), True), table(self.dest / "底盘总装.SLDASM", True)
        )

    def test_cross_assembly_driven_members(self):
        report = self.save("LK8016加强内垫板", {"height": 6.1})
        self.assertEqual(len(report["updated"]), 4)
        self.assertEqual(len({q["owner"] for q in report["solved"]}), 2)
        self.assertEqual(len([q for q in report["solved"] if "链轮" in q["name"]]), 2)
        for entry in report["solved"]:
            self.assertAlmostEqual(math.hypot(*entry["shiftMM"]), 0.1)

    def test_mirror_tracks_nine_bores(self):
        report = self.save("小腿-改1.15", {"C583D3": 4.18})
        self.assertEqual(report["mirrored"], ["镜向小腿-改1.15.SLDPRT"])
        base = self.dest / "小腿-改1.15.SLDPRT"
        child = self.dest / report["mirrored"][0]
        before = dims.geometry(self.root.with_name(child.name).read_bytes())
        after = dims.geometry(child.read_bytes())
        self.assertEqual(before[nd.FEATURES], after[nd.FEATURES])
        stock = nd.unpack(nd.find_block(nd.read_blocks(child.read_bytes()), links.STOCK), 2 * 1024**2)
        volumes = []
        for data in (after[nd.BODY], dims.geometry(base.read_bytes())[nd.BODY], stock):
            _, nodes, _, _ = dims.analytic(data)
            self.assertEqual(
                sum(n.name == "CYLINDER" and nd.near(n.values["radius"], 0.00209) for n in nodes), 9
            )
            volumes.append(dims.solid(data)[0]["volume_mm3"])
        self.assertLess(max(volumes) - min(volumes), 1e-5)


if __name__ == "__main__":
    unittest.main()
