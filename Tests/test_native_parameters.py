"""Integration tests using opt-in local documents. The repository carries no sample CAD files."""

import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeParameters as api
import SWMotion as motion
from SWProfile import detect


def fixture(key):
    return Path(os.environ[key]).resolve()


class NativeParameterTests(unittest.TestCase):
    def test_mass_checker_uses_only_in_memory_geometry(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            runtime = root / "py/bin"
            runtime.mkdir(parents=True)
            (runtime / "python").symlink_to(sys.executable)
            checker = root / "sld2step"
            checker.mkdir()
            (checker / "sld2step.py").write_text(
                "from types import SimpleNamespace\n"
                "def convert_file(path, *, out, glb):\n"
                "    assert out is None and glb is None and path.read_bytes() == b'fixture'\n"
                "    body = dict(valid=True, solids=1, face_errors=[], volume_mm3=125)\n"
                "    return SimpleNamespace(bodies=[body], errors=[], geom_checks={})\n"
            )
            source = root / "part.SLDPRT"
            source.write_bytes(b"fixture")
            with patch.object(api, "TOOLS", root):
                self.assertEqual(api.mass(source)["volume_mm3"], 125)
            self.assertEqual(source.read_bytes(), b"fixture")

    def test_reject_unknown_and_existing_target(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            source = folder / "input.SLDPRT"
            source.write_bytes(bytes(120))
            old = api.sha(source.read_bytes())
            with self.assertRaises(ValueError):
                api.execute(source, folder / "out.SLDPRT", {"sha": "wrong"}, "write")
            with self.assertRaises(ValueError):
                api.execute(source, source, {"sha": old}, "write")
            self.assertEqual(old, api.sha(source.read_bytes()))
            self.assertEqual(list(folder.iterdir()), [source])

    @unittest.skipUnless(os.getenv("AXIS_NATIVE_SLOT"), "Local slot part required")
    def test_dimensions_then_restore(self):
        source = fixture("AXIS_NATIVE_SLOT")
        raw = api.read(source)
        slot = detect(api.streams(raw))
        dims = {name: round(value[1] * 1000, 8) for name, value in slot.dims.items()}
        self.assertEqual(len(dims), 2)
        with tempfile.TemporaryDirectory() as tmp:
            current = source
            for i, values in enumerate(
                [{name: v + 0.1 for name, v in dims.items()}, dims]
            ):
                dest = Path(tmp) / f"changed-{i}.SLDPRT"
                digest = api.sha(api.read(current))
                api.execute(
                    current,
                    dest,
                    {
                        "sha": digest,
                        "parts": {"part": {"sha": digest, "dimensions": values}},
                    },
                    "write",
                )
                back = api.profile(dest, api.read(dest))
                self.assertEqual({f["name"]: f["mm"] for f in back["fields"]}, values)
                self.assertEqual(api.inventory(source), api.inventory(dest))
                current = dest
            self.assertEqual(api.read(source), raw)

    @unittest.skipUnless(
        os.getenv("AXIS_NATIVE_GUIDE"), "Local guided assembly required"
    )
    def test_release_then_restore(self):
        source = fixture("AXIS_NATIVE_GUIDE")
        raw = api.read(source)
        s = api.streams(raw)
        slide = next(
            x
            for x in motion.inspect(s, api.table(source, True)).values()
            if not x.face.suppressed
        )
        original = motion.references(s[motion.TREE])
        with tempfile.TemporaryDirectory() as tmp:
            current = source
            for i, gap in enumerate([1.25, 0.0]):
                payload = api.read(current)
                refs = api.assembly_files(current, api.streams(payload))
                hashes = {
                    key: api.sha(api.read(path)) for key, (path, _) in refs.items()
                }
                dst = Path(tmp) / f"trial{i}"
                api.execute(
                    current,
                    dst,
                    {
                        "sha": api.sha(payload),
                        "gaps": {str(slide.face.number): gap},
                        "references": hashes,
                    },
                    "write",
                )
                current = dst / current.parent.name / current.name
                result = api.streams(api.read(current))
                reopened = motion.inspect(result, api.table(current, True))[
                    slide.face.number
                ]
                self.assertEqual(reopened.face.suppressed, gap > 0)
                self.assertAlmostEqual(reopened.gap * 1000, gap, places=6)
                after = motion.references(result[motion.TREE])
                self.assertEqual(after.keys(), original.keys())
                for name, ref in after.items():
                    before = motion.transform(original[name])
                    now = motion.transform(ref)
                    self.assertEqual(now[:9], before[:9])
                    delta = motion.vector(now[9:12], before[9:12])
                    self.assertTrue(
                        motion.close(
                            delta,
                            motion.scale(
                                slide.axis, gap / 1000 if name == slide.name else 0
                            ),
                        )
                    )
            self.assertEqual(api.read(source), raw)


if __name__ == "__main__":
    unittest.main()
