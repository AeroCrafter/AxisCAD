"""SOLIDWORKS 2024 part compatibility. No vendor samples are bundled."""

import base64
import itertools
import json
import math
import os
import struct
import sys
import tempfile
import unittest
from pathlib import Path
from xml.etree import ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import Native2025 as sw
import SWArchive2025 as archive

SAMPLES = Path(os.environ.get("AXIS_SP5_SAMPLES",
                              Path.home() / "Library/Application Support/studio.aerocrafter.AxisCAD/Native2025/SP5"))
SAMPLE = SAMPLES / sw.BOX_2024[0]
BOX = dict(kind="box", low=[-40, -20, 0], high=[40, 20, 10], inner=0, volume=32000)
JOB = dict(parts=[BOX], assembly=False, strict=True, targetVersion=2024)


class Isolated(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.dest = self.root / "out"
        self.dest.mkdir()
        self.local = self.root / "samples"
        self.local.mkdir()

    def test_rejects_unverified_layouts(self):
        bad = self.root / "testpart100.sldprt"
        bad.write_bytes(b"not a 2024 tutorial part")
        with self.assertRaisesRegex(ValueError, "2024"):
            sw.install_box_2024(self.local, bad)
        self.assertFalse(list(self.local.iterdir()))
        with self.assertRaisesRegex(ValueError, "2024"):
            sw.write(self.local, self.dest, "p.SLDPRT", JOB)
        self.assertFalse(list(self.dest.iterdir()))

    def test_version_never_silently_falls_back(self):
        for version in [True, 2023, "2024", 2024.0, 2026, None]:
            with self.subTest(version=version), self.assertRaisesRegex(ValueError, "版本"):
                sw.write(self.local, self.dest, "p.SLDPRT", dict(JOB, targetVersion=version))
        for kind in ["polyhedron", "profile", "plate"]:
            for strict in [False, True]:
                with self.subTest(kind=kind, strict=strict), self.assertRaisesRegex(ValueError, "2024"):
                    sw.write(self.local, self.dest, "p.SLDPRT", dict(JOB, parts=[dict(BOX, kind=kind)], strict=strict))
        with self.assertRaisesRegex(ValueError, "2024"):
            sw.write(self.local, self.dest, "a.SLDASM", dict(JOB, assembly=True))
        self.assertFalse(list(self.dest.iterdir()))

    @unittest.skipUnless(SAMPLE.is_file(), "2024 box sample not installed")
    def test_independent_install_and_history(self):
        other = self.local / sw.SAMPLES["box"][0]
        other.write_bytes(b"leave the other release alone")
        sw.install_box_2024(self.local, SAMPLE)
        sw.install_box_2024(self.local, SAMPLE)
        self.assertEqual(other.read_bytes(), b"leave the other release alone")
        name = "模型 1.2.SLDPRT"
        project = json.dumps(dict(assembly=False, features=[dict(kind="pad", p=dict(w=80, h=40, depth=10))])).encode()
        sw.write(self.local, self.dest, name, dict(JOB, history=base64.b64encode(project).decode()))
        path = self.dest / name
        data = path.read_bytes()
        archive.verify(data)
        sw.restore(path, self.root / "read.json")
        self.assertEqual(project, (self.root / "read.json").read_bytes())
        with self.assertRaises(ValueError):
            sw.write(self.local, self.dest, name, JOB)
        self.assertEqual(path.read_bytes(), data)
        installed = self.local / SAMPLE.name
        installed.write_bytes(b"another file")
        with self.assertRaisesRegex(ValueError, "2024"):
            sw.install_box_2024(self.local, SAMPLE)
        self.assertEqual(installed.read_bytes(), b"another file")

    @unittest.skipUnless(SAMPLE.is_file(), "2024 box sample not installed")
    def test_sketch_depth_and_body(self):
        # Directly decode the SW24 layout, independent of the writer's offset table.
        sw.install_box_2024(self.local, SAMPLE)
        for name, item in [
            ("P.SLDPRT", BOX),
            ("偏移板 12.5 x 20.sldprt", dict(BOX, low=[-5, 7, 0], high=[7.5, 27, 2.5], volume=625)),
            ("plate-rebuilt-in-2024.SLDPRT", dict(BOX, low=[0, 0, 0], high=[90, 60, 5], volume=27000)),
        ]:
            with self.subTest(name=name):
                output = self.dest / name
                output.mkdir()
                sw.write(self.local, output, name, dict(JOB, parts=[item]))
                data = (output / name).read_bytes()
                archive.verify(data)
                streams = sw.read_document_bytes(data).streams()
                xml = ET.fromstring(streams["swXmlContents/Features"])
                self.assertEqual(xml.get("swVersion"), "17000")
                self.assertIn("_MO_VERSION_17000/History", streams)
                self.assertEqual(xml.find(".//{*}swFile").get("swPath"), name)
                features = streams[sw.FEATURES]
                bounds = [(l / 1000, h / 1000) for l, h in zip(item["low"], item["high"])]
                self.assertEqual(
                    {struct.unpack_from("<2d", features, i) for i in (6293, 6471, 6633, 6795)},
                    set(itertools.product(*bounds[:2])),
                )
                for i in (-1117, -629, -605):
                    self.assertEqual(struct.unpack_from("<d", features, i)[0], bounds[2][1])
                xt, _, _ = sw.read_partition(streams[sw.BODY])
                self.assertEqual(
                    {struct.unpack_from(">3d", xt, i) for i in (1816, 2024, 2064, 2104, 2172, 2240, 2461, 2501)},
                    set(itertools.product(*bounds)),
                )

    @unittest.skipUnless(all((SAMPLES / v[0]).is_file() for v in sw.SAMPLES_2024.values()), "2024 samples required")
    def test_circular_profiles(self):
        tutorial = self.root / "tutorial"
        for key, parent in [("box", "api"), ("cylinder", "api/AdvancedMates"), ("tube", "assemblyvisualize")]:
            base = tutorial / parent
            base.mkdir(parents=True, exist_ok=True)
            (base / sw.SAMPLES[key][0]).write_bytes((SAMPLES / sw.SAMPLES_2024[key][0]).read_bytes())
        sw.install_2024(self.local, tutorial)
        self.assertEqual(set(p.name for p in self.local.iterdir()), {v[0] for v in sw.SAMPLES_2024.values()})
        for kind, bore in [("tube", 4), ("cylinder", 0)]:
            folder = self.dest / kind
            folder.mkdir()
            name = "测试圆形拉伸 1.sldprt"
            item = dict(kind=kind, low=[-8, -8, 0], high=[8, 8, 3], inner=bore, volume=math.pi * (64 - bore**2) * 3)
            sw.write(self.local, folder, name, dict(JOB, parts=[item]))
            data = (folder / name).read_bytes()
            archive.verify(data)
            streams = sw.read_document_bytes(data).streams()
            self.assertIn("_MO_VERSION_17000/History", streams)
            xt, _, _ = sw.read_partition(streams[sw.BODY])
            self.assertIn(b"SCH_3501210_35102_13006", xt[:128])
            sketch = streams[sw.FEATURES]
            if bore:
                self.assertEqual(struct.unpack_from("<d", sketch, 7859)[0], .008)
                self.assertEqual(struct.unpack_from("<d", sketch, 8145)[0], .016)
                self.assertEqual(struct.unpack_from(">d", xt, 2240)[0], .004)
                self.assertEqual(struct.unpack_from(">d", xt, 1775)[0], .008)
                self.assertEqual(struct.unpack_from(">d", xt, 2762)[0], .003)
            else:
                self.assertAlmostEqual(math.hypot(*struct.unpack_from("<2d", sketch, 6708)), .008)
                self.assertEqual(struct.unpack_from(">d", xt, 1707)[0], .008)
                self.assertEqual(struct.unpack_from(">d", xt, 3148)[0], .003)

    @unittest.skipUnless(SAMPLE.is_file() and (SAMPLES / sw.SAMPLES["box"][0]).is_file(), "both releases required")
    def test_2025_default_job_and_2024_validation(self):
        for version in (2024, 2025):
            folder = self.dest / str(version)
            folder.mkdir()
            args = dict(JOB)
            if version == 2025:
                del args["targetVersion"]
            sw.write(SAMPLES, folder, "part.SLDPRT", args)
            data = (folder / "part.SLDPRT").read_bytes()
            streams = sw.read_document_bytes(data).streams()
            self.assertIn(f"_MO_VERSION_{17000 if version == 2024 else 18000}/History", streams)
            box, _, inner = sw.local_bounds(BOX, False)
            with self.assertRaises(ValueError):
                sw.verify_part(streams, data, BOX, box, inner, 2025 if version == 2024 else 2024)
            changed = bytearray(streams[sw.FEATURES])
            struct.pack_into("<d", changed, -629, .9)
            streams[sw.FEATURES] = changed
            with self.assertRaises(ValueError):
                sw.verify_part(streams, data, BOX, box, inner, version)


if __name__ == "__main__":
    unittest.main(verbosity=2)
