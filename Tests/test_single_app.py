"""Exercise the local installer in a temporary project without opening an app."""

import plistlib
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts import install_local as app


@unittest.skipUnless(sys.platform == "darwin", "macOS atomic workspace installs")
class SingleWorkspace(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.stage = self.home / "staging"
        self.stage.mkdir()
        self.release = self.home / "发布包"
        self.release.mkdir()
        self.cache = self.home / ".work"
        self.cache.mkdir()
        self.patch = patch.multiple(app, HOME=self.home, CACHE=self.cache)
        self.patch.start()
        self.addCleanup(self.patch.stop)
        self.src = self.stage / "AxisCAD-source.zip"
        self.binary = self.stage / "AxisCAD-AppleSilicon.zip"
        self.src.write_bytes(b"source")
        self.binary.write_bytes(b"binary")
        self.previous = self.home / app.LEGACY
        self.next = self.stage / app.NAME
        for path, content in [(self.previous, "prior"), (self.next, "new")]:
            (path / "Contents/MacOS").mkdir(parents=True)
            (path / "Contents/MacOS/AxisCAD").write_text(content)
            (path / "Contents/Info.plist").write_bytes(
                plistlib.dumps(dict(CFBundleIdentifier=app.IDENTITY, CFBundleExecutable="AxisCAD"))
            )
        (self.release / "AxisCAD-0.7.0-AppleSilicon.zip").write_bytes(b"old")

    def install(self, success=True):
        with (
            patch.object(app, "git", return_value="head"),
            patch.object(app, "inspect", return_value=success),
        ):
            app.activate("head", self.next, self.binary, self.src, True, self.previous)

    def test_migrate_reuse_and_archive(self):
        self.install()
        self.assertEqual(app.current(self.home), self.home / app.NAME)
        self.assertFalse(self.previous.exists())
        self.assertTrue((self.cache / "latest.json").is_file())
        self.assertEqual((self.home / app.NAME / "Contents/MacOS/AxisCAD").read_text(), "new")
        self.assertEqual(len(list(self.release.glob("*.zip"))), 2)
        self.assertEqual(len(list(self.cache.glob("*/previous.zip"))), 1)
        self.previous = self.home / app.NAME
        self.src.write_bytes(b"another source")
        self.binary.write_bytes(b"second")
        (self.next / "Contents/MacOS/AxisCAD").write_text("updated")
        self.install()
        self.assertEqual((self.previous / "Contents/MacOS/AxisCAD").read_text(), "updated")
        self.assertEqual(len(list(self.home.glob("*.app"))), 1)

    def test_failed_verification_rolls_back_bundle_and_packages(self):
        with self.assertRaises(RuntimeError):
            self.install(False)
        self.assertEqual(app.current(self.home), self.previous)
        self.assertEqual((self.previous / "Contents/MacOS/AxisCAD").read_text(), "prior")
        self.assertEqual((self.release / "AxisCAD-0.7.0-AppleSilicon.zip").read_bytes(), b"old")
        self.assertEqual(self.binary.read_bytes(), b"binary")

    def test_concurrent_tip_or_second_app_not_overwritten(self):
        with patch.object(app, "git", return_value="different"), self.assertRaises(RuntimeError):
            app.activate("head", self.next, self.binary, self.src, "sha", self.previous)
        self.assertTrue(self.previous.exists())
        (self.home / app.NAME).symlink_to(self.next)
        with self.assertRaises(RuntimeError):
            self.install()
        self.assertTrue(self.next.is_dir())
