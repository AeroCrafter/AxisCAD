"""Source-driven SP5 operations. Run with python3 -B Tests/test_native_program.py."""

import math
import tempfile
import unittest
from pathlib import Path

import test_native2025 as cases
import SWArchive2025 as archive
import SWDesign2025 as design
import SWProgram2025 as program
from test_native_design import graph, node

sw = cases.sw
RING = [[-40, -20], [40, -20], [40, 20], [-40, 20]]


def layers(key, depths, z=0.0):
    steps = []
    for i, d in enumerate(depths):
        base = f"{key}-{i}"
        sketch = node("s" + base, "sketch", "截面 " + str(i + 1))
        pad = node(base if i else key, "pad", "拉伸 " + str(i + 1), depth=d, merge=int(i > 0))
        pad.update(sketch=sketch["id"], target=key if i else "", section=dict(height=z, rings=[RING]))
        steps.extend([sketch, pad])
        z += d
    return steps


class Provenance(unittest.TestCase):
    def test_edges_follow_the_actual_section(self):
        step = program.Step(18, 24, [RING], 0, 6, False, False)
        part = program.Step(64, 70, [[[0, 2], [10, 2], [0, 8]]], 6, 3, False, False)
        model = program.Program([step, part])

        class Fixture:
            vertices = [(0, 2, 6), (10, 2, 6), (0, 2, 9), (10, 2, 9), (0, 8, 9)]
            faces = [((0, -1, 0), [], [(0, 1, 2)]), ((0, 0, 1), [], [(2, 3, 4)])]

        side, cap = program.face_owners(model, Fixture())
        self.assertEqual(side.key[:2], (83, 70))
        self.assertEqual(cap.key[:2], (81, 70))
        self.assertIn(",70,1,-1,0,", side.label)
        part.z = 36
        with self.assertRaises(ValueError):
            program.face_owners(model, Fixture())


@unittest.skipUnless(
    all((cases.LOCAL / sw.SAMPLES[k][0]).is_file() for k in ("box", "drill")), "SP5 layouts unavailable"
)
class Programs(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.output = Path(root.name)

    def test_many_distinct_histories_on_one_solid(self):
        for i, depths in enumerate(([3, 5], [1, 3, 4], [1] * 8, [0.5] * 16)):
            dest = self.output / str(i)
            dest.mkdir()
            request = dict(
                assembly=False, strict=True, parts=[cases.BOX], design=graph(["a"], layers("a", depths))
            )
            sw.write(cases.LOCAL, dest, "层.SLDPRT", request)
            doc = sw.read_document_bytes((dest / "层.SLDPRT").read_bytes())
            s = doc.streams()
            self.assertNotIn(archive.DESIGN, s)
            self.assertNotIn(b"moBaseBody_c", s[sw.FEATURES])
            _, _, slots, dims = design.native_index(sw, s)
            self.assertEqual(len(set(slot.key for slot in slots)), 2 * len(depths))
            self.assertEqual(
                [slot.original for slot in slots], [n["name"] for n in request["design"]["nodes"]]
            )
            self.assertEqual(archive.word(s[sw.FEATURES], 4), 18 + 2 * len(depths))
            self.assertEqual(archive.uint(s[sw.CONFIG], 2828), len(depths))
            offset = s["Contents/CMgr"].index(b"suObList") + 10
            self.assertEqual(archive.uint(s["Contents/CMgr"], offset), len(depths))
            for j, d in enumerate(depths):
                self.assertAlmostEqual(dims[2 * j + 1]["D1"] * 1000, d)
                self.assertEqual(archive.uint(s["Contents/CMgr"], offset + 4 + 12 * j), slots[2 * j + 1].key)
            self.assertEqual(list(dest.iterdir()), [dest / "层.SLDPRT"])

    def test_different_sketch_orders(self):
        # The wire, not the final triangulation, decides the sketch order.
        ops = layers("a", [2, 3, 3])
        for i in range(3):
            ops[i * 2 + 1]["section"]["rings"] = [RING[i:] + RING[:i]]
        sw.write(
            cases.LOCAL,
            self.output,
            "profile.SLDPRT",
            dict(parts=[cases.BOX], assembly=False, design=graph(["a"], ops), strict=True),
        )
        f = sw.read_document_bytes((self.output / "profile.SLDPRT").read_bytes()).streams()
        _, _, slots, _ = design.native_index(sw, f)
        for i in range(3):
            at = slots[i * 2].offset + len(design.text(slots[i * 2].original))
            self.assertTrue(
                math.dist(sw.doubles(f[sw.FEATURES], at + 239, 2), [x / 1000 for x in RING[i]]) < 1.0e-9
            )

    @unittest.skipUnless(
        all((cases.LOCAL / sw.SAMPLES[k][0]).is_file() for k in (1, 2, "contact", "distance")),
        "assembly layouts unavailable",
    )
    def test_mates_reference_the_generated_end_feature(self):
        upper = dict(cases.BOX, low=[-40, -20, 11], high=[40, 20, 19])
        ops = layers("a", [3, 5]) + layers("b", [2, 2, 4], 11)
        ops.append(dict(node("m", "mate", "分层间距", gap=3), target="b", other="a"))
        face = dict(index=1, axis=[0, 0, 1], point=[0, 0, 0], radius=0)
        link = dict(type=5, distance=0.003, left=face, right=dict(face, index=0, point=[0, 0, 0.008]))
        sw.write(
            cases.LOCAL,
            self.output,
            "model.SLDASM",
            dict(
                assembly=True,
                strict=True,
                parts=[cases.BOX, upper],
                design=graph(["a", "b"], ops, True),
                nativeContacts=[link],
                mateCount=1,
            ),
        )
        doc = sw.read_document_bytes((self.output / "model.SLDASM").read_bytes()).streams()
        mates = doc[sw.CONFIG + "-MatesList"]
        self.assertIn(design.text("分层间距"), mates)
        self.assertIn(b"moEndFace3IntSurfIdRep_c", mates)
        self.assertIn(design.text("moEndFace3IntSurfIdRep_c,70,1,0,0, \n"), mates)
        self.assertIn(design.text("moEndFaceSurfIdRep_c,24,0,0, \n"), mates)
        self.assertNotIn(archive.DESIGN, doc)
        self.assertEqual(len(list(self.output.iterdir())), 3)


if __name__ == "__main__":
    unittest.main()
