"""SP5 native record and reference tests. No tutorial files are redistributed."""

import tempfile
import unittest
from pathlib import Path

import test_native2025 as cases
from test_native_design import graph, node
import SWArchive2025 as archive
import SWCoincidence2025 as mates
import SWOperations2025 as ops

sw = cases.sw
root = cases.LOCAL
ring = [[-40, -20], [40, -20], [40, 20], [-40, 20]]


def surface(i, axis, point):
    return dict(index=i, axis=axis, point=point, radius=0)


class SelectedReferences(unittest.TestCase):
    def test_perpendicular_requires_the_actual_planes(self):
        a = surface(0, [1, 0, 0], [-0.04, 0, 0])
        b = surface(1, [0, 0, 1], [0, 0, 0.008])
        link = dict(type=2, left=a, right=b)
        parts = [cases.BOX, cases.BOX]
        self.assertEqual(mates.selected(parts, link).record, "moMatePerpendicular")
        self.assertIsNone(mates.selected(parts, dict(link, left=dict(a, point=[0, 0, 0]))))
        self.assertIsNone(mates.selected(parts, dict(link, right=dict(a, index=1))))
        self.assertIsNone(mates.selected(parts, dict(link, type=3)))

    def test_concentric_uses_selected_wall(self):
        a = dict(surface(0, [0, 0, 1], [0, 0, 0.002]), radius=0.008)
        b = dict(a, index=1, radius=0.007)
        link = dict(type=1, left=a, right=b)
        parts = [cases.PIN, cases.TUBE]
        self.assertEqual(mates.selected(parts, link).faces, ((0, True), (1, False)))
        self.assertIsNone(mates.selected(parts, dict(link, right=dict(b, radius=0.01))))
        self.assertIsNone(mates.selected(parts, dict(link, right=dict(b, point=[0.01, 0, 0]))))

    def test_invalid_optional_layout_is_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / ops.LAYOUTS["loft"][0]
            path.parent.mkdir(parents=True)
            path.write_bytes(b"wrong version")
            with self.assertRaises(ValueError):
                ops.installation(Path(folder))


@unittest.skipUnless(
    all(
        (root / k).is_file()
        for k in (
            "op-loft.sldprt",
            "op-line.sldprt",
            "op-wheel.sldprt",
            "op-coax.sldasm",
            "testpart100.sldprt",
            "simplehole.sldprt",
        )
    ),
    "local SP5 operation layouts unavailable",
)
class Authoring(unittest.TestCase):
    def test_varying_profile_count(self):
        for n in (2, 3, 7):
            _, s = sw.sample(root, "box")
            tree = ops.Tree(sw, s)
            layout = ops.layout(sw, root, "loft")[47438:49030]
            sections = [(0.003 * i, [(x * 0.001, y * 0.001) for x, y in ring]) for i in range(n)]
            tree.loft(dict(name="过渡", record=layout), sections, [f"层 {i}" for i in range(n)])
            tree.finish(s)
            self.assertEqual(tree.nodes[-1].parents, [x.uid for x in tree.nodes[:-1]])
            self.assertEqual(archive.word(s[sw.FEATURES], 4), 19 + n)
            self.assertEqual(s[sw.FEATURES].count(b"moBlend_c"), 1)
            self.assertNotIn(b"moExtrusion_c", s[sw.FEATURES])

    def test_count_spacing_and_parent_are_independent(self):
        for polar in (False, True):
            for n in (2, 5, 12):
                p = ops.Pattern(77, "重复", polar, n, 6.283185307179586 if polar else 0.015, (0, 0))
                data = p.encode(sw, root, 273, 309, 0, 0, 2)
                self.assertIn(ops.text("重复"), data)
                self.assertIn(ops.tag(97) + ops.short(1) + ops.short(273) + ops.tag(97), data)
                self.assertEqual(archive.uint(data, data.index(ops.text("D1")) + 30), n)
                self.assertAlmostEqual(sw.doubles(data, data.index(ops.text("D3")) + 30, 1)[0], p.increment)

    def test_end_face_to_side_without_history(self):
        with tempfile.TemporaryDirectory() as folder:
            dest = Path(folder)
            a = surface(0, [1, 0, 0], [-0.04, 0, 0])
            b = surface(1, [0, 0, 1], [0, 0, 0.008])
            second = dict(cases.BOX, low=[60, -20, 0], high=[140, 20, 8])
            inputs = [
                node("a", "pad", "底座", depth=8),
                node("b", "pad", "支撑", depth=8),
                dict(node("pair", "mate", "垂直定位", mode=2), target="a", other="b"),
            ]
            sw.write(
                root,
                dest,
                "test.SLDASM",
                dict(
                    assembly=True,
                    parts=[cases.BOX, second],
                    strict=True,
                    design=graph(["a", "b"], inputs, True),
                    mateCount=1,
                    nativeContacts=[dict(type=2, left=a, right=b)],
                ),
            )
            s = sw.read_document_bytes((dest / "test.SLDASM").read_bytes()).streams()
            self.assertNotIn(archive.DESIGN, s)
            data = s[sw.CONFIG + "-MatesList"]
            self.assertIn(b"moMatePerpendicular", data)
            self.assertIn(ops.text("垂直定位"), data)
            self.assertIn(ops.text("moFromSktEntSurfIdRep_c,24,4, \n"), data)
            self.assertIn(ops.text("moEndFaceSurfIdRep_c,24,1,0, \n"), data)


if __name__ == "__main__":
    unittest.main()
