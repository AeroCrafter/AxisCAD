"""Editable, history-independent reconstruction. Use the local native reader Python."""

import copy
import importlib.util
import math
import os
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeSimple as simple
import NativeRecognition as recognition
import NativeFeatureReader as features
import Native2025 as sw
from NativeDepth import digest


def record(*segments):
    return dict(plane=[(0, 0, 0), (1, 0, 0), (0, 1, 0)], segments=list(segments),
                guides=[False] * len(segments), curves=len(segments))


RECT = record([-20, 3, 60, 3], [-20, 3, -20, 43], [60, 43, 60, 3], [60, 43, -20, 43])
TUBE = record([8, 0, 8, 0, 0, 0, 0], [0, 4, 0, 4, 0, 0, 0])

SAMPLES = Path(os.environ.get("AXIS_SP5_SAMPLES",
                              Path.home() / "Library/Application Support/studio.aerocrafter.AxisCAD/Native2025/SP5"))
HAS_READER = features.reader() and importlib.util.find_spec("OCP") and (simple.nd.TOOLS / "sld2step").is_dir()


class SimpleExtrusions(unittest.TestCase):
    def test_stored_plane_and_edges(self):
        self.assertEqual(simple.profile(RECT), dict(kind="box", width=80, height=40, x=20, y=23))
        self.assertEqual(simple.profile(TUBE), dict(kind="tube", diameter=16, bore=8))
        self.assertEqual(simple.profile(record(TUBE["segments"][1])), dict(kind="cylinder", diameter=8, bore=0))

    def test_refuse_incomplete_sketch_or_different_geometry(self):
        diagonal, duplicate = copy.deepcopy(RECT), copy.deepcopy(RECT)
        diagonal["segments"][1] = [-20, 3, 60, 43]
        duplicate["segments"][0] = duplicate["segments"][1]
        arc, off_center = copy.deepcopy(TUBE), copy.deepcopy(TUBE)
        arc["segments"][0][2] = -8
        off_center["segments"][1][4] = 1
        for row in [diagonal, duplicate, arc, off_center, dict(TUBE, partial=True), dict(RECT, plane=[]),
                    dict(RECT, curves=5), dict(TUBE, guides=[]), dict(RECT, guides=[True] * 4)]:
            with self.subTest(record=row), self.assertRaises(ValueError):
                simple.profile(row)

    @unittest.skipUnless(HAS_READER, "native reader and Open CASCADE required")
    def test_no_axis_history_or_matching_filename_required(self):
        tested = 0
        for samples in [sw.SAMPLES, sw.SAMPLES_2024]:
            for kind in ["box", "tube", "cylinder"]:
                path = SAMPLES / samples[kind][0]
                if not path.is_file():
                    continue
                tested += 1
                with self.subTest(sample=path.name):
                    raw = path.read_bytes()
                    spec = recognition.recognize(path, dict(simpleExtrusion=True, sourceSHA=digest(raw)))
                    self.assertEqual(spec["kind"], kind)
                    self.assertEqual(path.read_bytes(), raw)
                    with self.assertRaisesRegex(ValueError, "原文件已发生变化"):
                        recognition.recognize(path, dict(simpleExtrusion=True, sourceSHA=""))
                    if kind == "box":
                        # A same-volume but translated solid must fail the intersection test.
                        body = sw.read_document_bytes(raw).streams()[sw.BODY]
                        with self.assertRaises(ValueError):
                            simple.verify_geometry(body, dict(spec, x=spec["x"] + 5))
                    if kind == "tube":
                        self.assertEqual((spec["diameter"], spec["bore"], spec["depth"]), (12.5, 4.8, .5))
                        self.assertAlmostEqual(spec["volume"], math.pi * (6.25 ** 2 - 2.4 ** 2) * .5)
        if not tested:
            self.skipTest("no locally installed tutorial parts")


if __name__ == "__main__":
    unittest.main(verbosity=2)
