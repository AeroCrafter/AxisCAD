"""Local synthetic SOLIDWORKS display fixtures. No customer model data required."""
import math
from pathlib import Path
import struct
import sys
import tempfile
import unittest

RES = Path(__file__).resolve().parents[1] / "Resources"
sys.path.insert(0, str(RES))
from AssemblyReader import DisplayLists, view_basis
from SWAppearance import Textures, pack_display, read_paint, saved_lights, strings
from sldprt.savedmesh import DESCRIPTORS


def string(s):
    return b"\xff\xfe\xff" + bytes([len(s)]) + s.encode("utf-16le")


def prop(rgb, texture="", alpha=1):
    return (b"\x34\x80" + bytes.fromhex(rgb) + bytes(9) + string("") * 2
            + struct.pack("<6d", 1, 1, .5, .25, 1-alpha, 0) + string(texture))


def reference(index):
    return struct.pack("<HI", 32767, index) if index >= 32767 else struct.pack("<H", index)


MARKER = struct.pack("<Ii", 1, -1)


def face(style, uv=False):
    blobs = [
        struct.pack("<I", 3), struct.pack("<9f", 0, 0, 0, 1, 0, 0, 0, 1, 0),
        struct.pack("<9f", *([0, 0, 1]*3)), struct.pack("<4I", 1, 9, 0, 3),
        struct.pack("<I", 4), bytes(4),
    ]
    raw = b"".join(struct.pack("<4I", size, kind, 2, len(blob)//size) + blob
                   for (size, kind), blob in zip(DESCRIPTORS, blobs))
    uv_data = struct.pack("<6f", 0, 0, 1.5, 0, 0, 1) if uv else b""
    return (b"\x3f\x80" + bytes(8) + raw + bytes(132)
            + struct.pack("<4I", 8, 100, 2, len(uv_data)//8) + uv_data + MARKER + style)


def body(style, visible=True):
    return (MARKER + b"\x4f\x80" + style
            + struct.pack("<5I", visible, 6, 1, 1, 0) + string(""))


class AppearanceTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.output = self.root / "out"
        self.output.mkdir()
        self.maps = Textures(self.root, None, self.output)

    def test_normals_uv_and_material_override(self):
        (self.root / "weave.JPG").write_bytes(b"texture")
        data = (face(prop("1240ff", r"D:\textures\weave.jpg", .65), uv=True)
                + face(reference(44000), uv=True) + face(prop("aabbcc"))
                + body(reference(44000)) + MARKER + prop("ffffff"))
        raw, item = pack_display(data, [0,0,0,1,1,0], {}, self.maps)
        self.assertEqual((item["vertices"], item["triangles"]), (9,3))
        blue, metal = item["groups"]
        self.assertEqual((blue["rgb"], metal["rgb"]), ("1240ff","aabbcc"))
        self.assertEqual((blue["uv"], blue["edges"], blue["strips"]), (True,True,2))
        self.assertAlmostEqual(blue["transparency"], .35)
        self.assertEqual((self.output / blue["texture"]).read_bytes(), b"texture")
        self.assertEqual(struct.unpack_from("<3f", raw, 6*12), (0,0,1))
        self.assertEqual(struct.unpack_from("<6f", raw, 6*24), (0,0,1.5,0,0,1))
        self.assertEqual(struct.unpack_from("<4I", raw, 6*32+8), (1,9,0,3))

    def test_body_visibility_and_part_inheritance(self):
        data = (face(reference(0)) + body(prop("ff0000"), False)
                + b"\x3d\x80\x01\0" + face(reference(0)) + body(prop("00ff00"))
                + b"\x3d\x80\x01\0" + face(reference(0)) + body(reference(0))
                + MARKER + prop("0000ff"))
        _, item = pack_display(data, None, {}, self.maps)
        self.assertEqual([g["rgb"] for g in item["groups"]], ["00ff00", "0000ff"])
        self.assertEqual(item["triangles"], 2)

    def test_reject_mismatched_bounds_and_bad_attributes(self):
        data = face(prop("0011ff"))
        self.assertIsNone(pack_display(data, [0,0,0,.01,1,1], {}, self.maps))
        self.assertIsNone(pack_display(data[:64], None, {}, self.maps))
        bad = prop("123456", alpha=math.nan)
        self.assertIsNone(read_paint(bad, 2, len(bad)))
        self.assertEqual(list(strings(b"\xff\xfe\xff\xff\x00\x01")), [])

    def test_restricted_texture_lookup_and_missing_cache(self):
        (self.root / "private.dds").write_bytes(b"test")
        (self.root / "link.dds").symlink_to(self.root / "private.dds")
        for name in ("link.dds", "../private.dds", "x.txt", "/tmp/X.jpg", "absent.dds", "ABSENT.DDS"):
            self.assertIsNone(self.maps.get(name))
        self.assertEqual(len(self.maps.missing), 5)
        self.assertFalse(list(self.output.iterdir()))
        self.assertEqual(self.maps.get("private.dds"), self.maps.get("PRIVATE.DDS"))

    def test_saved_view_lights(self):
        def record(ambient, diffuse, enabled=1):
            return (struct.pack("<3d5I", ambient, diffuse, .5, 0xffffff, 0, 0, 0, enabled)
                    + string("光源") + string("A") + bytes(40))

        direction = struct.pack("<3d", -3, 8, 5) + bytes(8)
        data = (b"moAmbientLight_c" + record(.15, 0)
                + b"moDirectionLight_c" + record(0, .84) + direction
                + b"\x30\x80" + record(0, .23, 0) + direction
                + b"\x30\x80" + record(0, .28) + direction)
        lights = saved_lights(data)
        self.assertEqual([x["intensity"] for x in lights], [.15, .84, .28])
        self.assertEqual(lights[1]["direction"], (-3, 8, 5))
        self.assertEqual(saved_lights(data[:-20]), [])
        self.assertEqual(saved_lights(b""), [])

    def test_orientation_and_component_name_with_extension(self):
        class Block:
            name = "Contents/Definition"
            expanded = 112
            def inflate(self):
                return bytes(40) + struct.pack("<9d", *self.matrix)
        block = Block()
        block.matrix = (1,0,0,0,0,1,0,-1,0)
        self.assertEqual(view_basis([block]), block.matrix)
        block.matrix = (0,)*9
        self.assertIsNone(view_basis([block]))
        block.name = "Contents/DisplayLists"
        block.inflate = lambda: (string(r"E:\parts\drive.SLDASM.SLDPRT") + string("drive.SLDASM")
                                  + face(prop("222222")))
        display = DisplayLists([block], self.maps)
        _, details = display.mesh("drive.sldasm.sldprt", {"swBoundingBox":"0 0 0 1 1 0"})
        self.assertEqual(details["groups"][0]["rgb"], "222222")


if __name__ == "__main__":
    unittest.main()
