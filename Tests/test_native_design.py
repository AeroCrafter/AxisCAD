"""Check authored operations independently of the optional AxisCAD project."""

import tempfile
import unittest
from pathlib import Path
from xml.etree import ElementTree as ET

import test_native2025 as cases
import SWArchive2025 as archive
import SWDesign2025 as design

sw = cases.sw


def node(key, kind, name, **params):
    return dict(id=key, kind=kind, name=name, parameters=params)


def graph(keys, nodes, assembly=False):
    return dict(version=1, bodies=keys, nodes=nodes, complete=True, assembly=assembly)


def base(depth=8):
    return [node("s", "sketch", "安装草图"), dict(node("a", "pad", "托架", depth=depth), sketch="s")]


def job(nodes):
    return dict(parts=[cases.BOX], assembly=False, strict=True, design=graph(["a"], nodes))


class Graph(unittest.TestCase):
    def test_invalid_dependencies_and_unsupported_operations(self):
        for ops, reason in [
            (base()[::-1], "托架"),
            (base() + [dict(node("edge", "fillet", "边缘圆角"), target="a")], "边缘圆角"),
            (base() + [node("b", "sketch", "单独草图")], "单独草图"),
            (base() + [dict(node("c", "cut", "压缩的切除"), target="a", suppressed=True)], "压缩的切除"),
            ([dict(base()[0], relations=[{"type": 3}]), base()[1]], "草图约束"),
        ]:
            with self.subTest(reason=reason), self.assertRaisesRegex(ValueError, reason):
                design.Plan.compile(job(ops))

    def test_copy_is_bound_to_the_source_at_creation(self):
        ops = base() + [
            dict(node("b", "move", "副本", copy=1), target="a"),
            dict(node("c", "hole", "后加孔"), target="a"),
        ]
        groups, _, _ = design.index_graph(graph(["b", "a"], ops, True))
        self.assertEqual([len(groups[key]) for key in ["b", "a"]], [1, 2])
        groups, _, _ = design.index_graph(dict(graph(["b"], ops, True), complete=False))
        self.assertEqual([o["name"] for o, _ in groups["b"]], ["托架"])

    def test_equal_names_and_dimensions_do_not_mask_wrong_profile(self):
        expected = [("19", "草图", "Sketch", {}), ("24", "拉伸", "Extrusion", {"D1": 0.008})]
        rows = [
            ["feature", "19", "草图", "moProfileFeature_c", "active"],
            ["feature", "24", "拉伸", "moExtrusion_c", "active"],
            ["uses sketch", "24", "20", "profile"],
            ["dimension", "24", "D1", ".008", "m"],
        ]
        with self.assertRaisesRegex(ValueError, "草图引用"):
            design.verify_rows(rows, expected)
        rows[2][2] = "19"
        design.verify_rows(rows, expected)
        rows[3][3] = ".8"
        with self.assertRaisesRegex(ValueError, "D1"):
            design.verify_rows(rows, expected)


@unittest.skipUnless(
    all((cases.LOCAL / n).is_file() for n, _ in sw.SAMPLES.values()), "SP5 layouts unavailable"
)
class Native(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dest = Path(temp.name)

    def streams(self, path):
        streams = sw.read_document_bytes(path.read_bytes()).streams()
        self.assertNotIn(archive.DESIGN, streams)
        return streams

    def test_same_solid_distinct_history(self):
        # Two pads have the same final B-rep as one pad. Never silently
        # flatten them into a single feature in strict mode.
        file = "模型.SLDPRT"
        merged = base(3) + [dict(node("b", "pad", "第二次拉伸", merge=1, depth=5), target="a")]
        for invalid, reason in [(merged, "第二次拉伸"), (base(7), "拉伸深度")]:
            with self.assertRaisesRegex(ValueError, reason):
                sw.write(cases.LOCAL, self.dest, file, job(invalid))
            self.assertFalse(list(self.dest.iterdir()))
        solids = []
        for i, names in enumerate(
            [("Boss-Extrude1", "Sketch1"), ("底草图 🛠", "底草图 🛠"), ("设计 A", "支架 & B"), ("D1", "D2")]
        ):
            folder = self.dest / str(i)
            folder.mkdir()
            ops = base()
            for op, name in zip(ops, names):
                op["name"] = name
            sw.write(cases.LOCAL, folder, file, job(ops))
            s = self.streams(folder / file)
            solids.append(s[sw.BODY])
            root = ET.fromstring(s[design.KEYWORDS].split(b"<?xml")[1].split(b"?>", 1)[1])
            expected = [names[0], names[1] + (" (2)" if names[0] == names[1] else "")]
            self.assertEqual([root.find(tag).get("Name") for tag in ("Sketch", "Extrusion")], expected)
            for name in expected:
                for key in (sw.FEATURES, "Header2", sw.CONFIG + "-ModelHeader"):
                    self.assertIn(design.text(name), s[key])
        self.assertEqual(len(set(solids)), 1)

    def test_insert_and_copy_with_named_mate(self):
        ops = [
            dict(node("one", "import", "插入"), component=graph(["a"], base())),
            dict(node("two", "move", "副本", copy=1, z=11), target="one"),
        ]
        mate = dict(node("mate", "mate", "间距", mode=0, gap=3), target="two", other="one")
        upper = dict(cases.BOX, low=[-40, -20, 11], high=[40, 20, 19])
        face = dict(index=1, axis=[0, 0, 1], radius=0, point=[0, 0, 0])
        contact = dict(type=5, distance=0.003, left=face, right=dict(face, index=0, point=[0, 0, 0.008]))
        request = dict(
            assembly=True, parts=[cases.BOX, upper], strict=True, mateCount=1, nativeContacts=[contact]
        )
        name = "装配.SLDASM"
        for error in [dict(mate, target="one"), dict(mate, parameters=dict(gap=2))]:
            request["design"] = graph(["one", "two"], ops + [error], True)
            with self.assertRaisesRegex(ValueError, "间距"):
                sw.write(cases.LOCAL, self.dest, name, request)
            self.assertFalse(list(self.dest.iterdir()))
        request["design"] = graph(["one", "two"], ops + [mate], True)
        sw.write(cases.LOCAL, self.dest, name, request)
        self.assertEqual({p.name for p in self.dest.iterdir()}, {name, "P00001.SLDPRT", "P00002.SLDPRT"})
        for file in self.dest.glob("*.SLDPRT"):
            s = self.streams(file)
            self.assertIn(design.text("托架"), s[sw.FEATURES])
            self.assertIn(design.text("安装草图"), s[sw.FEATURES])
        s = self.streams(self.dest / name)
        for key in (sw.CONFIG + "-MatesList", sw.CONFIG + "-ModelHeader", "Header2", sw.MANAGER):
            self.assertIn(design.text("间距"), s[key])


if __name__ == "__main__":
    unittest.main()
