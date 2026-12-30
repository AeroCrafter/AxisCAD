"""Same-tab native opening, including stale history and partial assembly sets."""

import base64
import hashlib
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeOpen
import Native2025 as sw
import SWArchive2025 as archive

LOCAL = Path(os.environ.get("AXIS_SP5_SAMPLES",
                            Path.home() / "Library/Application Support/studio.aerocrafter.AxisCAD/Native2025/SP5"))
BOX = dict(kind="box", low=[-40,-20,0], high=[40,20,10], inner=0, volume=32000)
VERIFIED = LOCAL / sw.BOX_2024[0]


def history(assembly=False):
    project = dict(assembly=assembly, features=[dict(kind="pad", p=dict(w=80,h=40,depth=10))])
    return base64.b64encode(json.dumps(project).encode()).decode()


class Opening(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.output = self.base / "out"
        self.output.mkdir()
        self.doc = self.base / "design.json"

    def test_non_cad_file_never_creates_a_project(self):
        self.assertIsNone(NativeOpen.editable(self.base / "missing.SLDPRT", self.doc))
        bad = self.base / "broken.SLDPRT"
        bad.write_bytes(b"not a CAD document")
        with self.assertRaises(ValueError):
            NativeOpen.editable(bad, self.doc)
        self.assertFalse(self.doc.exists())

    @unittest.skipUnless(VERIFIED.is_file(), "2024 box sample required")
    def test_embedded_file_uses_design_without_recognizing_geometry(self):
        path = self.output / "零件.sLdPrT"
        sw.write(LOCAL, self.output, path.name, dict(parts=[BOX], assembly=False, targetVersion=2024, history=history()))
        raw = path.read_bytes()
        with patch("NativeSimple.reconstruct", side_effect=AssertionError("unexpected recognition")):
            info = NativeOpen.editable(path, self.doc)
        self.assertEqual(info, dict(sha=hashlib.sha256(raw).hexdigest(), version=2024))
        self.assertEqual(self.doc.read_bytes(), base64.b64decode(history()))
        self.assertEqual(path.read_bytes(), raw)

    @unittest.skipUnless(VERIFIED.is_file(), "2024 box sample required")
    def test_modified_geometry_cannot_reuse_old_history(self):
        part = self.output / "A.SLDPRT"
        sw.write(LOCAL, self.output, part.name, dict(parts=[BOX], assembly=False, targetVersion=2024, history=history()))
        recipe = archive.get_design(part.read_bytes())
        other = dict(BOX, high=[50,20,10], volume=36000)
        changed = sw.part(LOCAL, other, False, part.name, 2024)[0]
        part.write_bytes(archive.attach(changed, recipe))
        with self.assertRaisesRegex(ValueError, "历史"):
            NativeOpen.editable(part, self.doc)
        self.assertFalse(self.doc.exists())

    @unittest.skipUnless(all((LOCAL / sw.SAMPLES[k][0]).is_file() for k in (1, "box")), "SP5 assembly samples required")
    def test_reference_fingerprints_must_match(self):
        path = self.output / "out.SLDASM"
        sw.write(LOCAL, self.output, path.name, dict(parts=[BOX], assembly=True, history=history(True)))
        reference = self.output / "P00001.SLDPRT"
        info = NativeOpen.editable(path, self.doc)
        self.assertEqual(info["references"], {reference.name:hashlib.sha256(reference.read_bytes()).hexdigest()})
        self.assertEqual(info["version"], 2025)
        self.doc.unlink()
        reference.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "P00001"):
            NativeOpen.editable(path, self.doc)
        self.assertFalse(self.doc.exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
