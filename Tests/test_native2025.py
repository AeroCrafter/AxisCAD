"""Run with python3 -B Tests/test_native2025.py. No vendor samples in Git."""

import itertools
import json
import math
import os
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from xml.etree import ElementTree as ET

RES = Path(__file__).resolve().parents[1] / "Resources"
sys.path.insert(0, str(RES))
import Native2025 as sw

LOCAL = Path(
    os.environ.get(
        "AXIS_SP5_SAMPLES",
        Path.home() / "Library/Application Support/studio.aerocrafter.AxisCAD/Native2025/SP5",
    )
)
BOX = dict(kind="box", low=[-40, -20, 0], high=[40, 20, 8], inner=0, volume=25600)
PIN = dict(kind="cylinder", low=[-8, -8, 0], high=[8, 8, 23], inner=0, volume=math.pi * 64 * 23)
TUBE = dict(kind="tube", low=[-14, -14, 0], high=[14, 14, 6], inner=7, volume=math.pi * 147 * 6)


class Limits(unittest.TestCase):
    def test_limits(self):
        for invalid in [
            dict(PIN, high=[9, 8, 23]),
            dict(PIN, low=[-8, -8, 2]),
            dict(BOX, inner=2),
            dict(TUBE, inner=15),
            dict(BOX, high=[0, 0, math.inf]),
        ]:
            with self.assertRaises(ValueError):
                sw.local_bounds(invalid, False)
        with tempfile.TemporaryDirectory() as root:
            dest = Path(root)
            for items, name in [
                ([BOX, BOX], "wrong.SLDPRT"),
                ([BOX], "../part.SLDPRT"),
                ([BOX], "part.STEP"),
                ([BOX], "a\0.SLDPRT"),
            ]:
                with self.assertRaises(ValueError):
                    sw.write(LOCAL, dest, name, dict(assembly=False, parts=items))
            with self.assertRaises(ValueError):
                sw.write(LOCAL, dest, "three.SLDASM", dict(assembly=True, parts=[BOX] * 3))
            self.assertFalse(list(dest.iterdir()))

    def test_wrong_version(self):
        with tempfile.TemporaryDirectory() as root:
            src = Path(root) / sw.SAMPLES["box"][0]
            src.write_bytes(b"invalid")
            with self.assertRaises(ValueError):
                sw.sample(src.parent, "box")


@unittest.skipUnless(LOCAL.is_dir(), "SP5 samples not installed")
class NativeFiles(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name)
        self.output = self.root / "staging"
        self.output.mkdir()

    def verify(self, file):
        data = file.read_bytes()
        doc = sw.read_document_bytes(data)
        streams = doc.streams()
        for chunk in doc.chunks:
            record = sw._find_toc_record(data, doc, data[7], chunk.name)
            self.assertIsNotNone(record)
            crc = zlib.crc32(streams[chunk.name])
            for pos in [chunk.offset, record]:
                self.assertEqual(
                    struct.unpack_from("<III", data, pos + 14), (crc, chunk.csz, len(streams[chunk.name]))
                )
        self.assertTrue(streams["PreviewPNG"].startswith(b"\x89PNG"))
        self.assertEqual(struct.unpack_from("<I", streams["Preview"])[0], len(streams["Preview"]) - 4)
        return streams

    def test_solids(self):
        for idx, item in enumerate([BOX, PIN, TUBE]):
            with self.subTest(profile=item["kind"]):
                name = f"测试零件 {idx}.SLDPRT"
                dest = self.output / str(idx)
                dest.mkdir()
                sw.write(LOCAL, dest, name, dict(assembly=False, parts=[item]))
                streams = self.verify(dest / name)
                doc, _ = sw.sample(LOCAL, item["kind"])
                source = doc.streams()
                for key in [sw.BODY, sw.FEATURES, sw.DISPLAY, "Preview", "PreviewPNG"]:
                    self.assertNotEqual(streams[key], source[key])
                self.assertEqual(
                    ET.fromstring(streams["swXmlContents/Features"]).find(".//{*}swFile").get("swPath"), name
                )
                original = (dest / name).read_bytes()
                with self.assertRaises(ValueError):
                    sw.write(LOCAL, dest, name, dict(assembly=False, parts=[item]))
                self.assertEqual((dest / name).read_bytes(), original)

    def test_relocated_components(self):
        # Check active references separately from the assembly's display cache.
        for first, second in itertools.product([BOX, PIN, TUBE], [None, BOX, PIN, TUBE]):
            with self.subTest(first=first["kind"], second=second and second["kind"]):
                items = [first]
                if second:
                    shifted = dict(second)
                    for k in ("low", "high"):
                        shifted[k] = [x + y for x, y in zip(second[k], (3.25, -24, 57))]
                    items.append(shifted)
                name = "组合.SLDASM"
                dest = self.output / (first["kind"] + "-" + str(second and second["kind"]))
                dest.mkdir()
                sw.write(LOCAL, dest, name, dict(assembly=True, parts=items))
                moved = self.root / ("移动后 " + dest.name)
                dest.rename(moved)
                streams = self.verify(moved / name)
                tree = ET.fromstring(streams[sw.TREE])
                self.assertEqual(tree.find(".//{*}swFile").get("swPath"), name)
                refs = [e.get("swPath") for e in tree.findall(".//{*}swFile") if e.get("swDocType") == "PART"]
                self.assertEqual(refs, [f"P{i + 1:05d}.SLDPRT" for i in range(len(items))])
                self.assertEqual(set(f.name for f in moved.iterdir()), {name, *refs})
                for idx, ref in enumerate(refs):
                    child = self.verify(moved / ref)
                    box, offset, inner = sw.local_bounds(items[idx], True)
                    sw.verify_part(child, (moved / ref).read_bytes(), items[idx], box, inner)
                    placement = tree.findall(".//{*}swReference")[idx].get("swTransform")
                    self.assertLess(math.dist(list(map(float, placement.split()))[12:15], offset), 1.0e-12)
                if first == PIN and second == TUBE:
                    readback = self.root / "readback"
                    subprocess.run(
                        [
                            sys.executable,
                            "-I",
                            "-B",
                            str(RES / "AssemblyReader.py"),
                            "read",
                            str(moved / name),
                            str(readback),
                        ],
                        check=True,
                    )
                    result = json.loads((readback / "result.json").read_text())
                    self.assertEqual(
                        (len(result["items"]), result["missing"], result["unplaced"]), (2, [], 0)
                    )
                    self.assertLess(
                        math.dist(result["items"][1]["transform"][12:15], [0.00325, -0.024, 0.057]), 1.0e-12
                    )

    def test_wrong_volume_and_partial_set(self):
        for items in [[dict(BOX, volume=100)], [PIN, dict(TUBE, volume=0)]]:
            with self.assertRaises(ValueError):
                sw.write(LOCAL, self.output, "bad.SLDASM", dict(assembly=True, parts=items))
            self.assertEqual(list(self.output.iterdir()), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
