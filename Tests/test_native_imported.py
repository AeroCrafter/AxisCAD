"""Regression tests for local bodies, including virtual assembly members."""

import json
import os
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeDepth as nd
import NativeBodyEdit as body
import NativeImported as imported
import NativeInline as inline
import NativeStation as station


class BodyTests(unittest.TestCase):
    def test_multichunk_rewrite_retains_record_tags_and_adjacent_partition(self):
        a, b = b"PS" + b"A" * 301, b"b" * 497

        def block(x):
            raw = zlib.compress(x)
            return struct.pack("<II", len(x), len(raw)) + raw

        chunks = block(a) + block(b) + bytes(4)
        record = struct.pack("<I16s", 20 + len(chunks), b"member-tag") + chunks
        entry = struct.pack("<IB", len(record) + 5, 0) + record
        data = bytes(12) + entry * 2
        records = body.local_bodies(data)
        content = a[:-1] + b"1" + b
        new = body.encode(record, content)
        self.assertEqual(new[4:20], record[4:20])
        updated = body.replace_local(data, records, {0: new})
        self.assertEqual([row[2] for row in body.local_bodies(updated)], [content, a + b])
        self.assertTrue(updated.endswith(entry))
        with self.assertRaises(ValueError):
            body.encode(record, content[:-1])
        with self.assertRaises(ValueError):
            body.encode(record, content + b"0")

    def test_only_identified_component_keys_can_be_used(self):
        for key in ("../a.sldprt", "a/part.sldprt", "a\\b.sldprt", "part.sldasm", "X.sldprt"):
            with self.assertRaises(ValueError):
                inline.source_data(b"", key)

    def test_inertia_about_translated_origin(self):
        self.assertEqual(body.inertia_shift(2, (1, -2, 3)), (26, 20, 10, 4, -6, 12))


@unittest.skipUnless(os.getenv("AXIS_FEATURE_PROJECT"), "Local project not configured")
class ImportFixture(unittest.TestCase):
    def setUp(self):
        self.top = Path(os.environ["AXIS_FEATURE_PROJECT"]).resolve()
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dest = Path(temp.name) / "copy"

    def test_embedded_and_independent_part(self):
        from AssemblyReader import inspect

        key = "黑色电池.step.sldprt"
        src = self.top.read_bytes()
        part, mesh = inline.source_data(src, key)
        job = dict(sourceSHA=nd.digest(src), component=key, partSHA=nd.digest(part), fields={"I3621": 4.98})
        saved = nd.save(self.top, self.dest, job)
        self.assertEqual(len(saved["updated"]), 4)
        new, display = inline.source_data((self.dest / self.top.name).read_bytes(), key)
        self.assertEqual(nd.digest(new), saved["sha"])
        self.assertNotEqual(mesh, display)
        self.assertNotEqual(part, new)
        for name in saved["updated"]:
            self.assertEqual(inline.original((self.dest / name).read_bytes(), key), new)
        single = self.dest.with_suffix(".SLDPRT")
        nd.save(self.top, single, dict(job, detach=True))
        self.assertEqual(single.read_bytes(), new)
        folder = self.dest.parent / "read"
        inspect(single, folder, None)
        doc = json.loads((folder / "result.json").read_bytes())
        self.assertGreater(doc["items"][0]["triangles"], 0)
        fields = doc["editable"][str(single)]["fields"]
        self.assertAlmostEqual(next(t for t in fields if t["key"] == "I3621")["mm"], 4.98)
        self.assertEqual(src, self.top.read_bytes())
        with self.assertRaises(ValueError):
            nd.save(self.top, self.dest.parent / "skip", dict(job, partSHA="stale"))
        self.assertFalse((self.dest.parent / "skip").exists())

    def test_prism_and_multibody_boss(self):
        for name, field, mm in [("齿圈-open.SLDPRT", "IP1", 7.98), ("M2006电机.SLDPRT", "IB3.92", 4.78)]:
            with self.subTest(name=name):
                part = self.top.with_name(name)
                raw = part.read_bytes()
                dest = self.dest.with_name(name)
                sig = nd.digest(raw)
                nd.save(part, dest, dict(part=str(part), partSHA=sig, sourceSHA=sig, fields={field: mm}))
                new = dest.read_bytes()
                result = imported.annotate(new, [dict(config="0")])
                self.assertTrue(any(x["key"] == field and x["mm"] == mm for x in result["fields"]))
                self.assertNotEqual(new, raw)
                self.assertEqual(part.read_bytes(), raw)

    def test_translated_tip_and_drafted_end(self):
        src = self.top.read_bytes()
        for key, field, mm in [
            ("5.step.step.sldprt", "IS1.1", 7.88),
            ("uwb遮挡范围模拟.step.sldprt", "IS2.0", 0.98),
            ("3.stp.sldprt", "IS2.22", 0.245),
        ]:
            with self.subTest(key=key):
                part, mesh = inline.source_data(src, key)
                old, new, updated = imported.change(part, {field: mm}, mesh)
                self.assertNotEqual(part, updated)
                self.assertAlmostEqual(
                    station.recognize(updated, imported.reshape(mesh, old, new)).profile.length * 1000, mm
                )
                with self.assertRaises(ValueError):
                    imported.change(part, {field: -0.1}, mesh)


if __name__ == "__main__":
    unittest.main()
