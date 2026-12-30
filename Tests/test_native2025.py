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
                sw.write(LOCAL, dest, "empty.SLDASM", dict(assembly=True, parts=[]))
            self.assertFalse(list(dest.iterdir()))

    def test_wrong_version(self):
        with tempfile.TemporaryDirectory() as root:
            src = Path(root) / sw.SAMPLES["box"][0]
            src.write_bytes(b"invalid")
            with self.assertRaises(ValueError):
                sw.sample(src.parent, "box")


@unittest.skipUnless(
    all((LOCAL / name).is_file() for key, (name, _) in sw.SAMPLES.items() if key != "distance"),
    "SP5 samples not installed",
)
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

    def test_variable_component_table(self):
        import SWArchive2025 as storage

        for n in (3, 7, 32):
            with self.subTest(n=n):
                dest = self.output / str(n)
                dest.mkdir()
                items = []
                for i in range(n):
                    x = dict((BOX, PIN, TUBE)[i % 3])
                    for name in ["low", "high"]:
                        x[name] = [p + d for p, d in zip(x[name], (105 * (i % 8), 64 * (i // 8), i * 0.25))]
                    items.append(x)
                name = "多组件.SLDASM"
                sw.write(LOCAL, dest, name, {"parts": items, "assembly": True})
                paths = {f.name for f in dest.iterdir()}
                self.assertEqual(len(paths), n + 1)
                result = (dest / name).read_bytes()
                storage.verify(result)
                data = self.verify(dest / name)
                xml = ET.fromstring(data[sw.TREE])
                external = [f.get("swPath") for f in xml.findall(".//{*}swFile")]
                self.assertEqual(set(external), paths)
                refs = xml.findall(".//{*}swReference")
                self.assertEqual(len({r.get("swID") for r in refs}), n)
                self.assertEqual(len(sw.read_directory(data[sw.DIR])), n)
                raw = data[sw.CONFIG]
                self.assertEqual(storage.word(raw, 90), n)
                self.assertEqual(storage.uint(raw, 18) + 58, raw.index(b"moRelMgr_c"))
                for stream in ["Header2", sw.MANAGER, sw.DISPLAY, sw.CONFIG + "-ModelHeader"]:
                    for filename in paths:
                        self.assertIn(filename.encode("utf-16le"), data[stream])
                manager = data[sw.MANAGER]
                self.assertEqual(storage.word(manager, manager.index(b"moBCNode_c") - 8), n + 1)
                self.assertEqual(storage.uint(data["Contents/CMgr"], 1031), n + 1)
                self.assertEqual(storage.word(data[sw.DISPLAY], 4465), n + 1)
                _, components, summary = sw.read_assembly(sw.read_blocks(result))
                self.assertEqual((len(components), summary.no_cached_mesh), (n, 0))

    def test_embedded_model(self):
        import base64

        design = dict(
            revision=1,
            assembly=True,
            features=[
                dict(kind="pad", id="A", p=dict(depth=8)),
                dict(kind="pad", id="B", p=dict(depth=6)),
                dict(kind="mate", target="A", other="B", p=dict(face=4, ref=5, gap=1.5)),
            ],
        )
        job = dict(
            parts=[BOX, TUBE], assembly=True, history=base64.b64encode(json.dumps(design).encode()).decode()
        )
        sw.write(LOCAL, self.output, "Frame.SLDASM", job)
        saved = self.output / "Frame.SLDASM"
        decoded = self.root / "project.json"
        sw.restore(saved, decoded)
        self.assertEqual(json.loads(decoded.read_bytes()), design)
        self.assertEqual(len(list(self.output.iterdir())), 3)
        part = self.output / "P00001.SLDPRT"
        part.write_bytes(part.read_bytes() + bytes(1))
        with self.assertRaises(ValueError):
            sw.restore(saved, self.root / "stale.json")
        self.assertFalse((self.root / "stale.json").exists())

    def test_imported_body_and_open_shell(self):
        import base64

        import SWBody2025 as body

        vertices = [(0, 0, 0), (80, 0, 0), (0, 40, 0), (0, 0, 10)]
        triangles = [(0, 2, 1), (0, 1, 3), (1, 2, 3), (2, 0, 3)]
        points = b"".join(struct.pack("<3d", *vertices[i]) for tri in triangles for i in tri)
        item = dict(
            kind="polyhedron",
            low=[0, 0, 0],
            high=[80, 40, 10],
            volume=80 * 40 * 10 / 6,
            triangles=base64.b64encode(points).decode(),
            inner=0,
            faceted=False,
        )
        job = dict(assembly=False, parts=[item])
        sw.write(LOCAL, self.output, "Pyramid.SLDPRT", job)
        contents = self.verify(self.output / "Pyramid.SLDPRT")
        self.assertIn(b"moBaseBody_c", contents[sw.FEATURES])
        self.assertEqual(len(list(sw.iter_tables(contents[sw.DISPLAY]))), 4)
        # Display tessellation can miss an extremum by a few microns.
        for d, ok in ((0.007, True), (0.06, False)):
            stage = self.output / str(d)
            stage.mkdir()
            curved = dict(item, faceted=True, high=[80 + d, 40, 10])

            def save():
                sw.write(LOCAL, stage, "mesh.SLDASM", dict(assembly=True, parts=[curved, PIN, BOX]))

            if ok:
                save()
            else:
                with self.assertRaisesRegex(ValueError, "0.03 mm"):
                    save()
        xt = body.unpack(contents[body.LOCAL])
        self.assertTrue(xt.startswith(b"PS"))
        self.assertEqual(xt[-4:], bytes([0, 1, 0, 1]))
        with self.assertRaises(ValueError):
            body.geometry(dict(item, triangles=base64.b64encode(points[:-72]).decode()), False)
        with self.assertRaises(ValueError):
            body.geometry(dict(item, volume=10), False)

    @staticmethod
    def plate(depth=8.0, radius=6.0, x=0.0, y=0.0, bottom=0.0):
        """Independent closed mesh. Eight arcs suffice to exercise exact circle recovery."""
        import base64

        def point(i, z):
            angle = math.pi * i / 4
            return (x + radius * math.cos(angle), y + radius * math.sin(angle), z)

        triangles = []
        high = bottom + depth
        corners = [(40, 21), (-40, 21), (-40, -21), (40, -21)]
        for i, (ax, ay) in enumerate(corners):
            bx, by = corners[(i + 1) % 4]
            a, b, c, d = (ax, ay, bottom), (bx, by, bottom), (bx, by, high), (ax, ay, high)
            triangles.extend(((a, b, c), (a, c, d)))
            for z, first, second in [(bottom, a, b), (high, d, c)]:
                p, q, r = [point(k, z) for k in (i * 2 + 1, i * 2 + 2, i * 2 + 3)]
                for tri in ((first, second, q), (second, r, q), (q, p, first)):
                    triangles.append(tri if z == high else tri[::-1])
        for i in range(8):
            a, b, c, d = point(i, bottom), point(i + 1, bottom), point(i + 1, high), point(i, high)
            triangles.extend(((a, c, b), (a, d, c)))
        raw = b"".join(struct.pack("<3d", *p) for t in triangles for p in t)
        return dict(
            kind="polyhedron",
            inner=0,
            low=[-40, -21, bottom],
            high=[40, 21, high],
            faceted=False,
            volume=(80 * 42 - math.pi * radius**2) * depth,
            triangles=base64.b64encode(raw).decode(),
            cylinders=[dict(start=[x, y, bottom], end=[x, y, high], radius=radius)],
        )

    def test_native_cut_without_private_history(self):
        import SWArchive2025

        for i, (depth, radius, cx, cy, base) in enumerate(
            [(8, 6, 0, 0, 0), (11, 4.25, 3, -2, -11), (7.25, 5, 1, 2, 0)]
        ):
            dest = self.output / str(i)
            dest.mkdir()
            item = self.plate(depth, radius, cx, cy, base)
            # Existing installations without the optional dimensioned sketch.
            from unittest.mock import patch

            with patch.dict(sw.SAMPLES, drill=("uninstalled.sldprt", "")):
                sw.write(LOCAL, dest, "bore.SLDPRT", dict(strict=True, assembly=False, parts=[item]))
            s = self.verify(dest / "bore.SLDPRT")
            self.assertNotIn(SWArchive2025.DESIGN, s)
            f = s[sw.FEATURES]
            for name in ["Sketch1", "Boss-Extrude1", "Sketch2", "Cut-Extrude1"]:
                self.assertIn(name.encode("utf-16le"), f)
            boss = f.index(b"moEndSpec_c") + len(b"moEndSpec_c")
            self.assertEqual(struct.unpack_from("<I", f, boss + 10)[0], int(base < 0))
            self.assertEqual(struct.unpack_from("<I", f, len(f) - 140 + 16)[0], 1)
            self.assertAlmostEqual(
                sw.doubles(f, f.index("D1".encode("utf-16le"), boss) + 26, 1)[0] * 1000, depth
            )
            xt, _, _ = sw.read_partition(s[sw.BODY])
            for at, expected in ((4441, base + depth), (4899, base), (5023, radius), (4975, cx), (4983, cy)):
                self.assertAlmostEqual(sw.doubles(xt, at, 1, ">")[0] * 1000, expected)
            self.assertNotIn(b"moBaseBody_c", f)

    def test_native_coincidence_requires_actual_picked_planes(self):
        import SWArchive2025

        top = dict(index=0, point=[0, 0, 0.004], axis=[0, 0, 1], radius=0)
        second = dict(top, index=1, point=[0, 0, 0.008])
        link = dict(type=0, left=top, right=second)
        block = dict(BOX, low=[50, -20, 0], high=[130, 20, 8])
        job = dict(
            parts=[self.plate(), block], strict=True, mateCount=1, assembly=True, nativeContacts=[link]
        )
        for bad in (
            dict(mateCount=2),
            dict(nativeContacts=[]),
            dict(nativeContacts=[dict(link, type=5)]),
            dict(nativeContacts=[dict(link, right=dict(second, point=[0, 0, 0]))]),
            dict(parts=[dict(self.plate(), faceted=True), block]),
            dict(parts=[self.plate(), dict(block, low=[50, -20, 1], high=[130, 20, 9])]),
        ):
            with self.assertRaises(ValueError):
                sw.write(LOCAL, self.output, "bad.SLDASM", job | bad)
            self.assertEqual(list(self.output.iterdir()), [])
        sw.write(LOCAL, self.output, "Flush.SLDASM", job)
        self.assertEqual(
            sorted(p.name for p in self.output.iterdir()), ["Flush.SLDASM", "P00001.SLDPRT", "P00002.SLDPRT"]
        )
        s = self.verify(self.output / "Flush.SLDASM")
        self.assertNotIn(SWArchive2025.DESIGN, s)
        m = s[sw.CONFIG + "-MatesList"]
        for label in ["Coincident1", "P00001-1@AxisSet", "P00002-1@AxisSet"]:
            self.assertIn(label.encode("utf-16le"), m)
        self.assertIn(b"moEndFaceSurfIdRep_c", m)
        self.assertIn(b"moFromSktEntSurfIdRep_c", m)
        self.assertNotIn("testpart100".encode("utf-16le"), m)
        self.assertIn("Extrude2".encode("utf-16le"), self.verify(self.output / "P00001.SLDPRT")[sw.FEATURES])
        dest = self.root / "unmated"
        dest.mkdir()
        sw.write(LOCAL, dest, "Loose.SLDASM", dict(assembly=True, parts=job["parts"]))
        self.assertNotIn(
            "Coincident1".encode("utf-16le"),
            self.verify(dest / "Loose.SLDASM").get(sw.CONFIG + "-MatesList", b""),
        )

    def test_independent_driving_diameters(self):
        import SWArchive2025
        import SWDrill2025

        # Exercise the native feature path separately from the Mac history
        # and the display. Multi-digit names change the MFC record lengths.
        for n in (1, 4, 12, 32):
            doc, stream = sw.sample(LOCAL, "drill")
            old = sw.doubles(stream[sw.LW], 4, 10)
            box = sw.bounds((-0.006 * n, -0.016, 0), (0.006 * n, 0.016, 0.008))
            holes = [((j - (n - 1) / 2) * 0.012, 0.0, 0.002 + (j % 8) * 0.0002) for j in range(n)]
            f = SWDrill2025.sketch(sw, stream[sw.FEATURES], old, box, holes)
            marker = f.index(b"sgCircleDim")
            self.assertEqual(struct.unpack_from("<H", f, marker - 8)[0], 2 * n)
            self.assertEqual(struct.unpack_from("<H", f, f.index(b"moDisplayRadialDim_c") - 8)[0], n)
            for j, (x, y, r) in enumerate(holes):
                at = 11595 if not j else 11904 + (j - 1) * 294
                self.assertLess(math.dist(sw.doubles(f, at, 2), (x, y)), 1e-12)
                self.assertAlmostEqual(sw.doubles(f, at + 142, 1)[0], x + r)
                encoded = f"D{j + 1}".encode("utf-16le")
                label = b"\xff\xfe\xff" + bytes([len(encoded) // 2]) + encoded
                at = f.index(label, f.index(label, marker) + len(label))
                self.assertAlmostEqual(sw.doubles(f, at + len(label) + 22, 1)[0], 2 * r)
            p = SWDrill2025.partition(sw, stream[sw.BODY], old, box, holes)
            xt, _, _ = sw.read_partition(p)
            for j, (x, y, r) in enumerate(holes):
                self.assertIn(struct.pack(">3d", x, y, box[5]), xt)
                self.assertIn(struct.pack(">3d", x, y, 0.0), xt)
                self.assertIn(struct.pack(">d", r), xt)
        item = self.plate(depth=11, radius=4.25, x=3, y=-2)
        sw.write(LOCAL, self.output, "drive.SLDPRT", dict(strict=True, assembly=False, parts=[item]))
        s = self.verify(self.output / "drive.SLDPRT")
        self.assertNotIn(SWArchive2025.DESIGN, s)
        self.assertIn(b"sgCircleDim", s[sw.FEATURES])
        self.assertNotIn(b"moBaseBody_c", s[sw.FEATURES])
        self.assertEqual(len(list(sw.iter_tables(s[sw.DISPLAY]))), 7)

    def test_stack_graph_and_partial_mate_failure(self):
        import SWArchive2025

        parts = []
        links = []
        for j in range(7):
            parts.append(dict(BOX, low=[-40, -20, 8 * j], high=[40, 20, 8 * j + 8]))
            if j:
                left = dict(index=j, point=[0, 0, 0], axis=[0, 0, 1], radius=0)
                links.append(dict(type=0, left=left, right=dict(left, index=j - 1, point=[0, 0, 0.008])))
        job = dict(assembly=True, parts=parts, nativeContacts=links, mateCount=6, strict=True)
        for changed in (
            links[:-1],
            links[:-1] + [dict(links[-1], type=5)],
            links[:-1] + [dict(links[-1], left=dict(links[-1]["left"], axis=[1, 0, 0]))],
        ):
            with self.assertRaises(ValueError):
                sw.write(LOCAL, self.output, "partial.SLDASM", job | dict(nativeContacts=changed))
            self.assertEqual(list(self.output.iterdir()), [])
        sw.write(LOCAL, self.output, "stack.SLDASM", job)
        s = self.verify(self.output / "stack.SLDASM")
        self.assertNotIn(SWArchive2025.DESIGN, s)
        self.assertEqual(len(list(self.output.iterdir())), 8)
        m = s[sw.CONFIG + "-MatesList"]
        self.assertEqual(struct.unpack_from("<IH", m), (177 + 4 * 5, 6))
        self.assertEqual(m.count(b"moMateCoincident"), 1)
        for j in range(6):
            title = f"Coincident{j + 1}".encode("utf-16le")
            for stream in (m, s[sw.MANAGER], s["Header2"], s[sw.CONFIG + "-ModelHeader"]):
                self.assertIn(title, stream)
            for k in range(2):
                tag = struct.pack("<5I", 34 + j, 2 * j + k, k, 2, 4813)
                pos = m.index(tag)
                self.assertAlmostEqual(sw.doubles(m, pos + 84, 1)[0], 0.008 * (j + 1))
                self.assertAlmostEqual(sw.doubles(m, pos + 108, 1)[0], -1 if not k else 1)
                self.assertIn(f"P{j + 2 - k:05d}-1@AxisSet".encode("utf-16le"), m)

    @staticmethod
    def polygon(n, height=9.0, offset=0.0):
        import base64

        ring = []
        for i in range(n):
            angle = (2 * math.pi * i + 0.41) / n
            radius = 28 if i % 2 == 0 or n < 6 else 15
            ring.append((radius * math.cos(angle), radius * math.sin(angle)))
        z = offset
        pts = []
        area = 0.0
        for p, q in zip(ring, ring[1:] + ring[:1]):
            area += (p[0] * q[1] - p[1] * q[0]) / 2
            a, b, c, d = (*p, z), (*q, z), (*q, z + height), (*p, z + height)
            pts.extend([(a, b, c), (a, c, d), ((0, 0, z), b, a), ((0, 0, z + height), d, c)])
        payload = b"".join(struct.pack("<3d", *p) for t in pts for p in t)
        return dict(
            kind="polyhedron",
            cylinders=[],
            faceted=False,
            inner=0,
            low=[min(x) for x in zip(*ring)] + [z],
            high=[max(x) for x in zip(*ring)] + [z + height],
            volume=area * height,
            triangles=base64.b64encode(payload).decode(),
        )

    def test_polygon_sketch_and_partition(self):
        import SWArchive2025

        for n in (3, 7, 12, 33):
            with self.subTest(n=n):
                d = self.output / str(n)
                d.mkdir()
                model = self.polygon(n)
                sw.write(LOCAL, d, "profile.SLDPRT", dict(parts=[model], assembly=False, strict=True))
                s = self.verify(d / "profile.SLDPRT")
                f = s[sw.FEATURES]
                self.assertNotIn(SWArchive2025.DESIGN, s)
                self.assertIn(b"moExtrusion_c", f)
                self.assertIn(b"sgLineHandle", f)
                self.assertNotIn(b"moBaseBody_c", f)
                self.assertEqual(struct.unpack_from("<H", f, 6214)[0], n)
                self.assertEqual(struct.unpack_from("<H", f, f.index(b"moSketchChain_c") + 15)[0], n)
                self.assertEqual(len(list(sw.iter_tables(s[sw.DISPLAY]))), n + 2)
                self.assertAlmostEqual(sw.doubles(f, f.index("D1".encode("utf-16le")) + 26, 1)[0], 0.009)
                xt, _, rest = sw.read_partition(s[sw.BODY])
                self.assertIn(b"(partition)", xt[:100])
                journal = zlib.decompress(rest[32:])
                self.assertIn(b"(deltas)", journal[:100])
                self.assertEqual(xt[-4:], bytes([0, 1, 0, 1]))
        (self.root / "empty").mkdir()
        with self.assertRaises(ValueError):
            sw.write(
                LOCAL,
                self.root / "empty",
                "tilted.SLDPRT",
                dict(parts=[self.polygon(7, offset=4)], assembly=False, strict=True),
            )

    @unittest.skipUnless((LOCAL / sw.SAMPLES["distance"][0]).is_file(), "distance example not installed")
    def test_mixed_mate_classes_and_dimensions(self):
        import SWArchive2025
        import SWCoincidence2025

        items = []
        contacts = []
        for i, level in enumerate((0, 12, 21, 34.5, 55)):
            items.append(self.polygon(7 + i, height=9, offset=level))
            if not i:
                continue
            face = dict(index=i, axis=[0, 0, 1], radius=0, point=[0, 0, -0.0045])
            contacts.append(
                dict(
                    type=[5, 0, 5, 3][i - 1],
                    distance=[0.003, 0, 0.0045, 0][i - 1],
                    left=face,
                    right=dict(face, index=i - 1, point=[0, 0, 0.0045]),
                )
            )
        job = dict(parts=items, assembly=True, strict=True, mateCount=4, nativeContacts=contacts)
        with self.assertRaises(ValueError):
            sw.write(
                LOCAL,
                self.output,
                "bad.SLDASM",
                job | dict(nativeContacts=[dict(contacts[0], distance=0.004)] + contacts[1:]),
            )
        self.assertFalse(list(self.output.iterdir()))
        sw.write(LOCAL, self.output, "mixed.SLDASM", job)
        s = self.verify(self.output / "mixed.SLDASM")
        self.assertNotIn(SWArchive2025.DESIGN, s)
        m = s[sw.CONFIG + "-MatesList"]
        self.assertEqual(struct.unpack_from("<H", m, 4)[0], 4)
        self.assertEqual(m.count(b"moMateDistanceDim_c"), 1)
        self.assertIn(b"moMateParallel", m)
        self.assertIn(b"moMateCoincident", m)
        for title in ["Distance1", "Coincident2", "Distance3", "Parallel4"]:
            for k in [sw.CONFIG + "-MatesList", "Header2", sw.MANAGER]:
                self.assertIn(SWCoincidence2025.label(title), s[k])
        offset = 0
        for expected in (0.003, 0.0045):
            offset = m.index(SWCoincidence2025.label("D1"), offset) + 30
            self.assertAlmostEqual(sw.doubles(m, offset, 1)[0], expected)
        self.assertEqual(len(list(self.output.iterdir())), 6)

    def test_replay_is_explicit_and_numeric(self):
        import SWMates2025

        face = dict(index=0, axis=[0, 0, 1], point=[0, 0, 0], area=0.001, radius=0)
        link = dict(left=face, right=dict(face, index=1), type=5, distance=0.012, angle=0)
        upper = dict(BOX, low=[-40, -20, 20], high=[40, 20, 28])
        job = dict(assembly=True, parts=[BOX, upper], links=[link])
        sw.write(LOCAL, self.output, "pair.SLDASM", job)
        macro = (self.output / "RestoreMates.swb").read_text()
        self.assertIn("model.AddMate5", macro)
        self.assertIn('AxisFind(model, "P00002", Array(0#, 0#, 0#, 0#, 0#, 1#', macro)
        self.assertNotIn("SaveAs", macro)
        self.assertNotIn("Shell(", macro)
        with self.assertRaises(ValueError):
            SWMates2025.number("a")
        with self.assertRaises(ValueError):
            SWMates2025.number(math.inf)


if __name__ == "__main__":
    unittest.main(verbosity=2)
