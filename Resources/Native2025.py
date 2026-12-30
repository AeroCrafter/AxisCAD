"""Local SOLIDWORKS writer for 2024 basic extrusions and 2025 SP5 parts and assemblies.

No vendor documents are bundled. Each layout is tied to the fingerprint of
a document in the user's own tutorial set. Unknown layouts are never patched.
Dimensions from the kernel are in mm. SW streams use metres.
"""

import hashlib
import itertools
import json
import math
import re
import struct
import sys
import zlib
from pathlib import Path
from typing import NamedTuple
from xml.etree import ElementTree as ET
from xml.sax.saxutils import escape

sys.path.insert(0, str(Path(__file__).with_name("StepRelayNative.pyz")))
sys.path.insert(1, str(Path(__file__).resolve().parent))
import SWDesign2025
import SWProgram2025
import SWOperations2025
import SWBody2025
import SWComponents2025
import SWFeatures2025
import SWPrism2025
from sldprt.assembly import read_assembly, read_directory
from sldprt.blocks import read_blocks
from sldprt.savedmesh import iter_tables, mesh_from_tables, read_saved_mesh
from swformat.chunks.toc import _find_toc_record
from swformat.io.reader import read_document_bytes
from swformat.io.writer import SpanPreserveError, serialize_with_toc

BOX_2024 = ("testpart100-2024.sldprt", "e056b605193cc95559ec2167c3a59cce1a82bab77881dca61d1ae1aee3fa84a7")
SAMPLES_2024 = {
    "box": BOX_2024,
    "cylinder": ("part1-2024.sldprt", "998d3cd83f5af422b0ccb00e16c5d5fe4cd2d7c8aefa11f7516e4a7e81f46929"),
    "tube": ("shaft washer-2024.sldprt", "80f67b916c03a4ec230672a219b956a96e1022b21a9904b3a5ae92dfe87fa0d2"),
}
SAMPLES = {
    "distance": ("frequency_16.sldasm", "6864f0f4047fee3554b0dabadc5d178d7a3a5b77fac20a09e2adf325d2bfe12d"),
    "drill": ("simplehole.sldprt", "7fb72891478d0289cd3e05d10b36c2553d8d275a3e9d53fe5c17e23683a2eb4e"),
    "plate": ("holecube.sldprt", "6420ddbc510cf97d08c8f52161a7d951f8d4fa06c5c1c406a5f281d3d668dc16"),
    "contact": (
        "testsmartassembly.sldasm",
        "4b1f9411ea18ae76b59451452bfbec8d583272050013d7bdcfe29b48aa149d14",
    ),
    "polyhedron": ("valve_guide.sldprt", "3cd4a75dafa03b5684d9ba56a86aa715647f33aadfbe6404d017ef94f8360e1b"),
    "box": ("testpart100.sldprt", "e6e12fce24a761ab5316241e9d662cf1bc24f5b639bf37c2d5df6cc9a31389b4"),
    "cylinder": ("part1.sldprt", "bd651b2c3cfab69c928d1501e8200f93648ec092ec3def22c2f9365abb321634"),
    "tube": ("shaft washer.sldprt", "ff1742c18831dae1ab8cb98e0ccf9130f80a6ae5d4ac88050551ab6a5ae3a4a8"),
    1: ("top_assy.sldasm", "efbc6dc7dbc9b1668470bfc79e9535f09fb69ff3ac721eb44e6b786aa6d9a2c1"),
    2: ("assem20.sldasm", "fb8cc5931151bbcfd4e307d9c081efe8ae2148fbc22f3967550314c47109e943"),
}
CONFIG = "Contents/Config-0"
BODY = CONFIG + "-Partition"
FEATURES = CONFIG + "-ResolvedFeatures"
LW = CONFIG + "-LWDATA"
DISPLAY = "Contents/DisplayLists"
TREE = "swXmlContents/COMPINSTANCETREE"
MANAGER = "SwDocContentMgr/SwDocContentMgrInfo"
DIR = "FaceTessellations/Directory"


def require(condition, message="SOLIDWORKS 文件结构检查失败，未保存。"):
    if not condition:
        raise ValueError(message)


def checked_sample(file, digest, release):
    require(
        file.is_file() and not file.is_symlink() and file.stat().st_size < 200000,
        f"缺少本机 {release} 样件 {file.name}。",
    )
    data = file.read_bytes()
    require(hashlib.sha256(data).hexdigest() == digest, f"{file.name} 与已校验的 {release} 版不符。")
    return data


def install_2024(folder, source, kind=None):
    # A user can supply individual documents or the tutorial directory.
    # Check the entire selection before writing, never replace another release.
    paths = {"box": "api", "cylinder": "api/AdvancedMates", "tube": "assemblyvisualize"}
    if kind:
        selected = {kind: source}
    elif source.is_dir():
        selected = {}
        for key, parent in paths.items():
            name = SAMPLES[key][0]
            path = source / name if (source / name).exists() else source / parent / name
            if path.is_file():
                selected[key] = path
    else:
        selected = {k: source for k in paths if source.name.casefold() == SAMPLES[k][0]}
    require(selected, "请选择 2024 教程文件夹或对应的矩形、圆柱、圆管样件。")
    pending = {}
    for key, path in selected.items():
        name, digest = SAMPLES_2024[key]
        data = checked_sample(path, digest, "2024")
        dest = folder / name
        if dest.exists() or dest.is_symlink():
            checked_sample(dest, digest, "2024")
        else:
            pending[dest] = data
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    for dest, data in pending.items():
        with dest.open("xb") as output:
            output.write(data)


def install_box_2024(folder, source):
    install_2024(folder, source, "box")


def sample(folder, kind, version=2025):
    name, digest = (SAMPLES_2024 if version == 2024 else SAMPLES)[kind]
    doc = read_document_bytes(checked_sample(folder / name, digest, "2024" if version == 2024 else "2025 SP5"))
    return doc, {k: bytearray(v) for k, v in doc.streams().items()}


def serialize(doc, streams):
    originals = doc.streams()
    for chunk in doc.chunks:
        if streams[chunk.name] != originals[chunk.name]:
            chunk.modified_payload = bytes(streams[chunk.name])
    try:
        data = serialize_with_toc(doc, level=9)
    except SpanPreserveError as e:
        # Assembly directories have additional offset invariants. Do not
        # append or shift records to force a write into an undersized slot.
        raise ValueError("新数据超出样件的原有记录空间，未写出文件。") from e
    # The property-oriented writer keeps the original CRC. A CAD reader
    # that follows the directory validates both copies against inflated data.
    raw = bytearray(data)
    for chunk in doc.chunks:
        if chunk.modified_payload is None:
            continue
        record = _find_toc_record(data, doc, data[7], chunk.name)
        require(record is not None)
        checksum = zlib.crc32(chunk.modified_payload)
        for offset in (chunk.offset + 14, record + 14):
            require(struct.unpack_from("<I", raw, offset)[0] == zlib.crc32(originals[chunk.name]))
            struct.pack_into("<I", raw, offset, checksum)
    data = bytes(raw)
    back = read_document_bytes(data)
    readback = back.streams()
    require(readback == streams, "SOLIDWORKS 文件回读数据不一致。")
    for chunk in back.chunks:
        record = _find_toc_record(data, back, data[7], chunk.name)
        require(record is not None)
        for offset in (chunk.offset + 14, record + 14):
            require(
                struct.unpack_from("<III", data, offset)
                == (zlib.crc32(readback[chunk.name]), chunk.csz, len(readback[chunk.name])),
                "SOLIDWORKS 文件目录校验失败。",
            )
    require(
        [(c.name, c.offset, c.csz) for c in doc.chunks] == [(c.name, c.offset, c.csz) for c in back.chunks],
        "SOLIDWORKS 文件目录位置改变。",
    )
    return data, readback


def put(buf, pos, *values, endian="<"):
    struct.pack_into(endian + str(len(values)) + "d", buf, pos, *values)


def doubles(buf, pos, n, endian="<"):
    return struct.unpack_from(endian + str(n) + "d", buf, pos)


def bounds(low, high):
    return (
        tuple((a + b) / 2 for a, b in zip(low, high)) + tuple(high) + tuple(low) + (math.dist(low, high) / 2,)
    )


def replace_box(buf, old, new):
    src = struct.pack("<10d", *old)
    require(src in buf)
    buf[:] = buf.replace(src, struct.pack("<10d", *new))


def model_bounds(s, box):
    old = doubles(s[LW], 4, 10)
    for key in ["Header2", CONFIG + "-ModelHeader", LW, CONFIG, DISPLAY]:
        replace_box(s[key], old, box)
    return old


def ref_planes(s, kind, box):
    # Construction planes extend 5 percent beyond the extrusion each side.
    center, size = box[:3], [(a - b) * 0.55 for a, b in zip(box[3:6], box[6:9])]
    planes = [(0, 1), (0, 2), (2, 1)]
    for p, (u, v) in enumerate(planes):
        lo, hi = [0.0] * 3, [0.0] * 3
        for j in (u, v):
            lo[j], hi[j] = center[j] - size[j], center[j] + size[j]
        if kind == "tube":
            continue
        put(s[LW], (341, 735, 1133)[p], *bounds(lo, hi))
        point, extent, origin = (
            [(3262, 3409, 3456), (3781, 3975, 4022), (4351, 4545, 4592)]
            if kind == "box"
            else [(3533, 3680, 3727), (4052, 4246, 4293), (4622, 4816, 4863)]
        )[p]
        corner = [[lo[0], hi[1], 0.0], [lo[0], 0.0, lo[2]], [0.0, hi[1], hi[2]]][p]
        put(s[FEATURES], point, *corner)
        put(s[FEATURES], extent, size[u], -size[u], size[v], -size[v])
        put(s[FEATURES], origin, *bounds(lo, hi)[:3])


def read_partition(data):
    length, tag, size, count = struct.unpack_from("<I16sII", data)
    require(length == count + 32 and data[length - 4 : length + 4] == bytes(8))
    primary = zlib.decompress(data[28 : 28 + count])
    require(len(primary) == size and primary.startswith(b"PS") and b"(partition)" in primary[:96])
    return bytearray(primary), tag, data[length:]


def partition(xt, tag, rest):
    raw = zlib.compress(xt, 9)
    return struct.pack("<I16sII", len(raw) + 32, tag, len(xt), len(raw)) + raw + bytes(4) + rest


# Each row is relative to the known SP5 layout. These are distinct serialization
# regions. Both templates keep their own document version, kernel schema and IDs.
class BoxOffsets(NamedTuple):
    partition: int
    sketch: int
    feature: int
    dimension: int


BOX_OFFSETS = {2025: BoxOffsets(0, 0, 0, 0), 2024: BoxOffsets(-88, -1, -27, -28)}

# In the SP5 box partition: 12 line origins, 8 point records and 6 planes.
# Local coordinates are selected from the high/low corners per axis.
VERTICES = (1904, 2112, 2152, 2192, 2260, 2328, 2549, 2589)
BOX_POINTS = (
    1747,
    1839,
    *VERTICES,
    2993,
    3060,
    3127,
    3194,
    3293,
    3392,
    3491,
    3590,
    3689,
    3788,
    4188,
    4472,
    4563,
    4654,
)


def box_body(xt, features, old, box, offsets):
    for pos in BOX_POINTS:
        pos += offsets.partition
        new = []
        for i, value in enumerate(doubles(xt, pos, 3, ">")):
            j = i + 3 if value == old[i + 3] else i + 6
            require(abs(value - old[j]) < 1.0e-12)
            new.append(box[j])
        put(xt, pos, *new, endian=">")
    put(xt, 4930 + offsets.partition, box[5], endian=">")
    box_features(features, box, offsets)


def box_features(features, box, offsets=BOX_OFFSETS[2025]):
    x, y, z = box[3:6]
    a, b, _ = box[6:9]
    for pos, px, py in [(6294, a, y), (6472, x, b), (6634, a, b), (6796, x, y)]:
        put(features, pos + offsets.sketch, px, py)
    for pos in [9160, 9386]:
        put(features, pos + offsets.feature, *box[:3], box[9] * 2)
    put(features, 10371 + offsets.feature, z)
    for pos in [10443, 10931, 10955]:
        put(features, pos + offsets.dimension, z)
    for pos in [10403, 10427]:
        put(features, pos + offsets.dimension, x, b)
    for pos in [10769, 10793]:
        put(features, pos + offsets.dimension, -z)
    offset = (x - a) * 0.1
    put(features, 10013 + offsets.feature, x + offset, b + 0.0001, z / 2)
    put(features, 10600 + offsets.dimension, -x)
    put(features, 10616 + offsets.dimension, -b)
    put(features, 10689 + offsets.dimension, offset)


# Verified layouts of the circular extrusion templates. The upper plane of
# a cylinder is separate from the two cylinder records in the partition.
class RoundLayout(NamedTuple):
    height: tuple
    outer: tuple
    inner: tuple
    sketch: tuple
    boss: int
    dim: int


ROUND_LAYOUTS = {
    (2024, "cylinder"): RoundLayout((1675, 2017, 3148), (1707, 1831, 2073), (), (6708,), 10169, 10240),
    (2025, "cylinder"): RoundLayout((1763, 2105, 3081), (1795, 1919, 2161), (), (6709,), 10193, 10265),
    (2024, "tube"): RoundLayout(
        (1743, 2085, 2315, 2647, 2762), (1775, 1899, 2141), (2240, 2371, 2794), (6647, 7263), 13236, 13307
    ),
    (2025, "tube"): RoundLayout(
        (1899, 2241, 2471, 2803, 2918), (1931, 2055, 2297), (2396, 2527, 2950), (6648, 7264), 13242, 13314
    ),
}


def round_geometry(xt, f, layout, box, inner):
    r, h = box[3], box[5]
    for offsets, value in [(layout.height, h), (layout.outer, r), (layout.inner, inner)]:
        for pos in offsets:
            put(xt, pos, value, endian=">")
    for pos, radius in zip(layout.sketch, (r, inner)):
        # The original circle is defined by its centre and a rim point.
        x, y = doubles(f, pos, 2)
        factor = radius / math.hypot(x, y)
        put(f, pos, x * factor, y * factor)
    put(f, layout.boss, h)
    at = layout.dim
    put(f, at, h)
    for pos in (at - 40, at - 16):
        put(f, pos, r)
    if not inner:
        for pos in (layout.boss - 1183, layout.boss - 969):
            put(f, pos, h / 2, box[9] * 2)
        for pos in (at + 488, at + 512):
            put(f, pos, h)
        put(f, at + 157, -r)
        put(f, at + 246, r / 5)
        for pos in (at + 326, at + 350):
            put(f, pos, -h)


def display_faces(d, kind, old, box, inner):
    # Retain strip order, connectivity, face IDs and normals. Cylinder and
    # ring scaling is radial, so the existing unit normals remain valid.
    tables = list(iter_tables(bytes(d)))
    require(len(tables) == {"box": 6, "cylinder": 3, "tube": 4}[kind])
    for t in tables:
        start, count = t.descriptors[1]

        def remap(pt):
            if kind == "box":
                return tuple(box[j + 3] if abs(pt[j] - old[j + 3]) < 1.0e-6 else box[j + 6] for j in range(3))
            x, y, z = pt
            radial = math.hypot(x, y)
            if radial < 1.0e-10:
                return (0.0, 0.0, box[5] if z > old[5] / 2 else 0.0)
            radius = inner if inner and abs(radial - 0.0024) < 1.0e-7 else box[3]
            return (x * radius / radial, y * radius / radial, box[5] if z > old[5] / 2 else 0.0)

        for j in range(count):
            at = start + j * 12
            point = struct.unpack_from("<3f", d, at)
            struct.pack_into("<3f", d, at, *remap(point))
        if kind == "box":
            lo, hi = list(box[6:9]), list(box[3:6])
            fixed = doubles(d, t.end + 12, 10)
            for i in range(3):
                if fixed[3 + i] == fixed[6 + i]:
                    hi[i] = lo[i] = box[i + 3] if fixed[i] == old[i + 3] else box[i + 6]
            put(d, t.end + 12, *bounds(lo, hi))
        else:
            face = doubles(d, t.end + 12, 10)
            r = inner if inner and abs(face[3] - 0.0024) < 1.0e-7 else box[3]
            put(
                d,
                t.end + 12,
                *bounds((-r, -r, box[5] if face[8] > 0 else 0.0), (r, r, box[5] if face[5] > 0 else 0.0)),
            )
    # Matching edge coordinates are doubles widened from single precision.
    values = {}
    for i in (3, 4, 5, 6, 7):
        if old[i]:
            values[old[i]] = box[i]
            values[struct.unpack("<f", struct.pack("<f", old[i]))[0]] = struct.unpack(
                "<f", struct.pack("<f", box[i])
            )[0]
    if inner:
        values.update({0.0024: inner, -0.0024: -inner})
    subs = {struct.pack("<d", x): struct.pack("<d", y) for x, y in values.items()}
    pattern = re.compile(b"|".join(map(re.escape, subs)))
    for i, t in enumerate(tables):
        a = t.end + 92
        b = tables[i + 1].start - 40 if i + 1 < len(tables) else min(len(d), a + 520)
        d[a:b] = pattern.sub(lambda m: subs[m.group()], d[a:b])


def tube_dimensions(f, box, inner, rest, version):
    r, h = box[3], box[5]
    layout = ROUND_LAYOUTS[version, "tube"]
    # The diameter tags precede two different variable-length records.
    for pos in (7859 if version == 2024 else 7861, layout.boss - 4056, layout.boss - 3822, layout.boss - 3798):
        put(f, pos, 2 * inner)
    for pos in (8145 if version == 2024 else 8149, layout.boss - 2501, layout.boss - 2267, layout.boss - 2243):
        put(f, pos, 2 * r)
    for pos in (318, 342, 488, 512):
        put(f, layout.dim + pos, h)
    put(f, layout.boss - 335, 1.2 * r)
    put(f, layout.boss - 319, h / 2)
    put(f, layout.dim + 165, -r)
    put(f, layout.dim + 246, r / 5)
    # This template also retains the previous partition for a rollback.
    length, tag, size, count = struct.unpack_from("<I16sII", rest, 4)
    delta = bytearray(zlib.decompress(rest[32 : 32 + count]))
    require(len(delta) == size and b"(deltas)" in delta[:96])
    for positions, value in [
        ((1856, 2107, 2581, 3003, 3107), h),
        ((2139, 2533, 2637), inner),
        ((2741, 3059, 3139), r),
    ]:
        for pos in positions:
            put(delta, pos, value, endian=">")
    return rest[:4] + partition(delta, tag, rest[4 + length :])


def local_bounds(item, assembly):
    kind = item["kind"]
    require(kind in ("box", "cylinder", "tube"))
    low = tuple(v / 1000 for v in item["low"])
    high = tuple(v / 1000 for v in item["high"])
    require(len(low) == len(high) == 3 and all(math.isfinite(v) and abs(v) < 100 for v in low + high))
    x, y, z = (b - a for a, b in zip(low, high))
    require(min(x, y, z) >= 0.000009999 and max(x, y, z) <= 10.0000001)
    inner = item["inner"] / 1000
    require((kind == "tube" and 0 < inner < x / 2) or (kind != "tube" and inner == 0))
    if kind != "box":
        require(abs(x - y) < 1.0e-9)
    origin = ((low[0] + high[0]) / 2, (low[1] + high[1]) / 2, low[2])
    if not assembly:
        require(abs(low[2]) < 1.0e-9, "单零件须从 XY 基准面向上拉伸，当前模型有 Z 偏移。")
        if kind == "box":
            origin = (0.0, 0.0, 0.0)
        else:
            require(math.hypot(*origin[:2]) < 1.0e-9, "单个圆柱或圆管须沿原点的 Z 轴拉伸。")
    box = bounds((low[0] - origin[0], low[1] - origin[1], 0.0), (high[0] - origin[0], high[1] - origin[1], z))
    return box, origin, inner


def verify_part(contents, data, item, box, inner, version=2025):
    # Check the actual PS partition, then independently inflate the display
    # records through the reader also used by the macOS document viewer.
    xt, _, _ = read_partition(contents[BODY])
    kind = item["kind"]
    marker = 17000 if version == 2024 else 18000
    require(f"_MO_VERSION_{marker}/History" in contents)
    require(ET.fromstring(contents["swXmlContents/Features"]).get("swVersion") == str(marker))
    features = contents[FEATURES]
    if kind == "box":
        offsets = BOX_OFFSETS[version]
        vertices = {doubles(xt, p + offsets.partition, 3, ">") for p in VERTICES}
        corners = {doubles(features, p + offsets.sketch, 2) for p in (6294, 6472, 6634, 6796)}
        require(corners == set(itertools.product(*zip(box[3:5], box[6:8]))))
        # Renaming the part changes a variable-length path before the extrusion.
        # The three depth records have the same distance to the end in both files.
        require(all(doubles(features, len(features) - n, 1) == (box[5],) for n in (1117, 629, 605)))
        require(vertices == set(itertools.product(*zip(box[3:6], box[6:9]))))
        xyz = list(zip(*vertices))
        volume = math.prod(max(row) - min(row) for row in xyz)
    else:
        layout = ROUND_LAYOUTS[version, kind]
        r, h, bore = box[3], box[5], inner
        for offsets, value in [(layout.height, h), (layout.outer, r), (layout.inner, bore)]:
            require(all(doubles(xt, p, 1, ">")[0] == value for p in offsets))
        for pos, radius in zip(layout.sketch, (r, bore)):
            require(math.isclose(math.hypot(*doubles(features, pos, 2)), radius, rel_tol=1e-10))
        # Dimension and its two extent records follow the variable-length title.
        tail = 1095 if inner else 1121
        require(all(doubles(features, len(features) - tail + n, 1)[0] == h for n in (0, 488, 512)))
        if bore:
            for pos, radius in zip((7859, 8145) if version == 2024 else (7861, 8149), (bore, r)):
                require(doubles(features, pos, 1)[0] == 2 * radius)
        volume = math.pi * (r * r - bore * bore) * h
    require(
        math.isclose(volume * 1.0e9, item["volume"], rel_tol=2.0e-8, abs_tol=1.0e-10),
        "零件体积与建模内核不一致。",
    )
    mesh = read_saved_mesh(read_blocks(data))
    require(mesh is not None and mesh.triangles, "零件显示数据不完整。")
    verify_mesh(mesh, box, kind, inner)
    return mesh


def verify_mesh(mesh, box, kind, inner):
    lo, hi = box[6:9], box[3:6]
    points = [tuple(v / 1000 for v in p) for p in mesh.vertices]
    eps = max(2.0e-8, max(map(abs, box)) * 2.0e-7)
    require(
        points and all(all(a - eps <= x <= b + eps for a, x, b in zip(lo, p, hi)) for p in points),
        "显示数据超出实体范围。",
    )
    require(abs(min(p[2] for p in points) - lo[2]) < eps and abs(max(p[2] for p in points) - hi[2]) < eps)
    if kind in ("polyhedron", "plate", "profile"):
        for axis in range(3):
            require(
                abs(min(p[axis] for p in points) - lo[axis]) < eps
                and abs(max(p[axis] for p in points) - hi[axis]) < eps
            )
        return
    if kind == "box":
        require(all(any(math.dist(a, p) < eps for p in points) for a in itertools.product(*zip(lo, hi))))
    else:
        radii = [math.hypot(p[0] - box[0], p[1] - box[1]) for p in points]
        require(abs(max(radii) - (hi[0] - lo[0]) / 2) < eps)
        if inner:
            require(abs(min(radii) - inner) < eps)


def thumbnail(s, meshes):
    """Render both document thumbnails from the updated world-space triangles."""
    w, h = 256, 192

    def projection(point, offset):
        x, y, z = (a + 1000 * b for a, b in zip(point, offset))
        return 0.8 * x + 0.6 * y, 0.36 * x - 0.48 * y - 0.8 * z, 0.48 * x - 0.64 * y + 0.6 * z

    shapes = [([projection(p, v) for p in mesh.vertices], mesh.triangles) for mesh, v in meshes]
    xx, yy, _ = zip(*(p for points, _ in shapes for p in points))
    scale = 0.84 * min(w / (max(xx) - min(xx)), h / (max(yy) - min(yy)))
    dx = (w - scale * (min(xx) + max(xx))) / 2
    dy = (h - scale * (min(yy) + max(yy))) / 2
    depth = [-math.inf] * (w * h)
    pixels = bytearray(w * h)
    palette = [(248, 250, 252)]
    for base in [(169, 186, 203), (213, 158, 95)]:
        palette.extend(tuple(min(255, int(v * (0.54 + i / 31 * 0.66))) for v in base) for i in range(32))
    for idx, (points, triangles) in enumerate(shapes):
        pts = [(scale * x + dx, scale * y + dy, z * scale) for x, y, z in points]
        for i, j, k in triangles:
            x, y, z = pts[i]
            a, b, c = pts[j][0] - x, pts[j][1] - y, pts[j][2] - z
            u, v, q = pts[k][0] - x, pts[k][1] - y, pts[k][2] - z
            det = a * v - b * u
            if abs(det) < 1.0e-10:
                continue
            nx, ny, nz = b * q - c * v, c * u - a * q, det
            light = math.copysign(1, nz) * (-0.38 * nx - 0.63 * ny + 0.67 * nz) / math.hypot(nx, ny, nz)
            tone = 1 + (idx % 2) * 32 + max(0, min(31, round(10 + 21 * light)))
            for py in range(
                max(0, math.floor(min(y, y + b, y + v))), min(h, math.ceil(max(y, y + b, y + v)))
            ):
                for px in range(
                    max(0, math.floor(min(x, x + a, x + u))), min(w, math.ceil(max(x, x + a, x + u)))
                ):
                    r = ((px + 0.5 - x) * v - (py + 0.5 - y) * u) / det
                    t = (a * (py + 0.5 - y) - b * (px + 0.5 - x)) / det
                    if r >= -1.0e-7 and t >= -1.0e-7 and r + t <= 1.0000001:
                        at = py * w + px
                        distance = z + c * r + q * t
                        if distance > depth[at]:
                            depth[at] = distance
                            pixels[at] = tone
    rows = [pixels[y * w : (y + 1) * w] for y in range(h)]

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    s["PreviewPNG"] = b"".join(
        [
            b"\x89PNG\r\n\x1a\n",
            chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 3, 0, 0, 0)),
            chunk(b"PLTE", b"".join(bytes(rgb) for rgb in palette)),
            chunk(b"IDAT", zlib.compress(b"".join(b"\0" + row for row in rows), 9)),
            chunk(b"IEND", b""),
        ]
    )
    colors = b"".join(bytes(rgb[::-1]) + b"\0" for rgb in palette)
    dib = (
        struct.pack("<IiiHHIIiiII", 40, w, h, 1, 8, 0, len(pixels), 0, 0, len(palette), 0)
        + colors
        + b"".join(reversed(rows))
    )
    s["Preview"] = struct.pack("<I", len(dib)) + dib


def part_name(s, filename):
    name = "swXmlContents/Features"
    root = ET.fromstring(s[name])
    file = root.find(".//{*}swFile")
    path = file.get("swPath")
    title = Path(filename).stem
    xml = s[name].decode()
    xml = xml.replace(path, escape(filename, {'"': "&quot;"}))
    xml = xml.replace(
        'swReference="' + Path(path.split(chr(92))[-1]).stem + '"',
        'swReference="' + escape(title, {'"': "&quot;"}) + '"',
    )
    s[name] = xml.encode()
    label = Path(path.split(chr(92))[-1]).stem.lower()
    for key in ("Header2", CONFIG + "-ModelHeader", FEATURES, "Contents/CMgr", MANAGER):
        text_records(s[key], {label: title})


def check_target(version, assembly, item):
    require(type(version) is int and version in (2024, 2025), "不支持此 SOLIDWORKS 版本。")
    if version == 2024:
        require(not assembly and item["kind"] in SAMPLES_2024, "2024 格式支持单个矩形、圆柱或圆管拉伸。请另存为其他格式。")


def part(folder, item, assembly, filename, version=2025):
    check_target(version, assembly, item)
    if item.get("recipe"):
        return SWOperations2025.write(sys.modules[__name__],folder,item,filename)
    if isinstance(item.get("program"), SWProgram2025.Program):
        return SWProgram2025.write(sys.modules[__name__], folder, item, filename)
    if item["kind"] == "profile":
        return SWPrism2025.write(sys.modules[__name__], folder, item, filename)
    if item["kind"] == "plate":
        return SWFeatures2025.plate(sys.modules[__name__], folder, item, assembly, filename)
    if item["kind"] == "polyhedron":
        return SWBody2025.imported(sys.modules[__name__], folder, item, assembly, filename)
    kind = item["kind"]
    doc, s = sample(folder, kind, version)
    box, placement, inner = local_bounds(item, assembly)
    old = model_bounds(s, box)
    xt, tag, rest = read_partition(s[BODY])
    if kind == "box":
        box_body(xt, s[FEATURES], old, box, BOX_OFFSETS[version])
    else:
        round_geometry(xt, s[FEATURES], ROUND_LAYOUTS[version, kind], box, inner)
        if kind == "tube":
            rest = tube_dimensions(s[FEATURES], box, inner, rest, version)
    s[BODY] = partition(xt, tag, rest)
    ref_planes(s, kind, box)
    display_faces(s[DISPLAY], kind, old, box, inner)
    part_name(s, filename)
    d = bytes(s[DISPLAY])
    thumbnail(s, [(mesh_from_tables(d, list(iter_tables(d))), (0.0, 0.0, 0.0))])
    data, back = serialize(doc, s)
    mesh = verify_part(back, data, item, box, inner, version)
    return data, box, placement, mesh, back[DISPLAY]


def radial_face(display, t, face, box, bore):
    # Lightweight assembly rendering uses a closed strip. The referenced
    # SLDPRT always retains the analytic circles and cylindrical surfaces.
    pts, normals = [], []
    radius, height = box[3], box[5]
    sides = 32

    def xy(i):
        a = math.tau * (i % sides) / sides
        return round(math.cos(a), 12), round(math.sin(a), 12)

    if (bore and face < 2) or (not bore and face > 0):
        top = face == (0 if bore else 1)
        z = height if top else 0.0
        if bore:
            for i in range(sides + 1):
                x, y = xy(i if top else -i)
                pts.extend([(bore * x, bore * y, z), (radius * x, radius * y, z)])
        else:
            for i in range(sides):
                angle = (i + 1) // 2 if i % 2 else -(i // 2)
                x, y = xy(angle if top else -angle)
                pts.append((radius * x, radius * y, z))
        normals = [(0.0, 0.0, 1.0 if top else -1.0)] * len(pts)
    else:
        inner = face == 3
        for i in range(sides + 1):
            x, y = xy(i)
            r = bore if inner else radius
            for z in (0.0, height) if inner else (height, 0.0):
                pts.append((r * x, r * y, z))
                normals.append((-x, -y, 0.0) if inner else (x, y, 0.0))

    def vector(values):
        return b"".join(struct.pack("<3f", *pt) for pt in values)

    def descriptor(size, count, data):
        return struct.pack("<4I", size, 100 if size == 12 else 8, 2, count) + data

    n = len(pts)
    count = 2 * n - 2
    return b"".join(
        [
            struct.pack("<II", n - 2, 1),
            display[t.start - 32 : t.start],
            descriptor(4, 1, struct.pack("<I", n)),
            descriptor(12, n, vector(pts)),
            descriptor(12, n, vector(normals)),
            descriptor(4, count, struct.pack("<I", 1) + bytes(4 * count - 4)),
            descriptor(4, 1, struct.pack("<I", count)),
            descriptor(1, count, bytes(count)),
        ]
    )


def face_record(entry, stamp, display, box, bore, poly=False):
    faces = list(iter_tables(display))
    out = bytearray(struct.pack("<I8sI", entry.index, bytes.fromhex(entry.id), len(faces)))
    for face, t in enumerate(faces):
        # Part face records include an extra UI reference after the vertex
        # list. In an assembly that tail is replaced by a 12-byte stamp.
        first = display.index(b"\xff\xfe\xff", t.end + 92)
        second = display.index(b"\xff\xfe\xff", first + 4)
        # A drilled cap carries one more edge reference for each inner wire.
        extra = 36 * max(0, len(faces) - 7) if poly else 0
        require(320 <= first - t.end <= 360 + extra and 416 <= second - t.end <= 620 + extra)
        if poly or len(faces) == 6:
            out.extend(display[t.start - 40 : t.end])
        else:
            out.extend(radial_face(display, t, face, box, bore))
        out.extend(display[t.end : second - 42])
        out.extend(stamp)
    return out


def text_records(data, names, assembly_file=None):
    # SW CArchive Unicode strings. A change in spelling must also change
    # the count of UTF-16 units, including the instance paths in the cache.
    marker = b"\xff\xfe\xff"
    edits = []
    for m in re.finditer(marker, data):
        i = m.end()
        if i >= len(data) or not 0 < data[i] < 255:
            continue
        end = i + 1 + 2 * data[i]
        try:
            old = data[i + 1 : end].decode("utf-16le")
        except UnicodeDecodeError:
            continue
        new = old
        for src, target in names.items():
            if old.lower().endswith(("\\" + src + ".sldprt", "\\" + src + ".sldasm")):
                new = (
                    assembly_file
                    if assembly_file and old.lower().endswith(".sldasm")
                    else target + "." + old.split(".")[-1].upper()
                )
                break
            if old.lower() == src or old.lower().startswith(src + "-1") or ("@" + src) in old.lower():
                new = re.sub(re.escape(src), lambda _: target, new, flags=re.I)
        if new != old:
            raw = new.encode("utf-16le")
            require(len(raw) < 510)
            edits.append((i, end, bytes([len(raw) // 2]) + raw))
    for i, end, repl in reversed(edits):
        data[i:end] = repl


def number_list(values):
    return " ".join(format(x, ".16g") for x in values)


def instance_xml(data, names, parts, overall, filename):
    root = ET.fromstring(data)
    ET.register_namespace("", root.tag.split("}")[0][1:])
    models = {m.get("id"): m for m in root.findall(".//{*}swModel")}
    files = {e.get("id"): e for e in root.findall(".//{*}swFile")}
    config = root.find(".//{*}swConfiguration")
    owner = models[config.get("swModelRef")]
    refs = owner.findall("{*}swReference")
    require(len(parts) == len(refs))
    for model, box in [(owner, overall)] + [(models[r.get("swModelRef")], p[1]) for r, p in zip(refs, parts)]:
        label = names[model.get("swName").lower()]
        model.set("swName", label)
        model.set("swBoundingBox", number_list(box[6:9] + box[3:6]))
        record = files[model.get("swFileRef")]
        record.set("swPath", filename if model is owner else label + ".SLDPRT")
    config.set("swReference", owner.get("swName"))
    for r, p in zip(refs, parts):
        model = models[r.get("swModelRef")]
        r.set("swName", model.get("swName"))
        r.set("swComponentName", model.get("swName"))
        r.set("swTransform", "1 0 0 0 0 1 0 0 0 0 1 0 " + number_list(p[2]) + " 1")
        info = ET.fromstring(read_document_bytes(p[0]).streams()["swXmlContents/Features"])
        files[model.get("swFileRef")].set("swCreationTime", info.find(".//{*}swFile").get("swCreationTime"))
        model.set("swLastModifiedStamp", info.find(".//{*}swModel").get("swLastModifiedStamp"))
    return b'<?xml version="1.0" encoding="UTF-8"?>\r\n' + ET.tostring(root, encoding="utf-8")


def fixed_layout(folder, items, parts, filename):
    doc, s = sample(folder, len(parts))
    keys = ["P%05d" % (i + 1) for i in range(len(parts))]
    if len(parts) == 2:
        names = {"block20": keys[0], "cylinder20": keys[1], "assem20": "AxisSet"}
        positions = [(280, 5912, 850, 7923), (1013, 8861, 1190, 10480)]
    else:
        names = {"electronic housing": keys[0], "top_assy": "AxisSet"}
        positions = [(304, 6772, 992, 13884)]
    overall = bounds(
        [min(a) / 1000 for a in zip(*(i["low"] for i in items))],
        [max(a) / 1000 for a in zip(*(i["high"] for i in items))],
    )
    model_bounds(s, overall)
    entries = read_directory(bytes(s[DIR]))
    require(len(entries) == len(parts))
    key = "FaceTessellations/" + entries[0].chunk
    records = s[key]
    starts = [records.index(struct.pack("<I", e.index) + bytes.fromhex(e.id)) for e in entries] + [
        len(records)
    ]
    updated = bytearray()
    for i, (entry, part, loc) in enumerate(zip(entries, parts, positions)):
        _, box, offset, _, display = part
        config, view, mgr, other = loc
        for stream, pos in [(CONFIG, config), (DISPLAY, view), (MANAGER, mgr)]:
            require(doubles(s[stream], pos + 24, 1) == (1.0,))
            put(s[stream], pos, *offset)
        for stream, pos in [(CONFIG, config + 34), (DISPLAY, view + 33), (DISPLAY, other)]:
            put(s[stream], pos, *box)
        stamp = records[starts[i + 1] - 12 : starts[i + 1]]
        updated.extend(
            face_record(
                entry,
                stamp,
                display,
                box,
                items[i]["inner"] / 1000,
                items[i]["kind"] in ("polyhedron", "plate", "profile"),
            )
        )
    s[key] = updated
    s[TREE] = instance_xml(s[TREE], names, parts, overall, filename)
    for stream in [
        CONFIG,
        DISPLAY,
        MANAGER,
        "Header2",
        CONFIG + "-ModelHeader",
        "Contents/CMgr",
        DIR,
        "ThirdPtyStore/VisualStates",
    ]:
        text_records(s[stream], names, filename)
    thumbnail(s, [(p[3], p[2]) for p in parts])
    # The configuration stores the length of the variable reference table.
    # Shortening a Windows path or renaming a component changes this field.
    struct.pack_into("<I", s[CONFIG], 18, s[CONFIG].index(b"moRelMgr_c") - 58)
    if any(item["kind"] in ("polyhedron", "plate", "profile") for item in items):
        data = SWComponents2025.pack(doc, s)
        return data, read_document_bytes(data).streams()
    return serialize(doc, s)


def assembly(folder, items, parts, filename, contacts=()):
    if len(parts) > 2 or contacts:
        data, back = SWComponents2025.build(sys.modules[__name__], folder, items, parts, filename, contacts)
    else:
        data, back = fixed_layout(folder, items, parts, filename)
    keys = ["P%05d" % (i + 1) for i in range(len(parts))]
    _, components, report = read_assembly(read_blocks(data))
    require(len(components) == len(parts) and not report.no_cached_mesh, "装配体显示记录不完整。")
    for key, c, item, p in zip(keys, components, items, parts):
        require(c.name == key + "-1@AxisSet" and not c.hidden)
        require(math.dist(c.transform[12:15], p[2]) < 1.0e-10, "装配位置回读不符。")
        expected = bounds([x / 1000 for x in item["low"]], [x / 1000 for x in item["high"]])
        if item["kind"] == "polyhedron":
            # The discretized display of even an exact tilted cylinder can
            # miss a true extremum. Compare the placed mesh with the saved
            # part display, and separately bound its deviation from OCCT.
            local, shift = p[1:3]
            actual = bounds(
                [x + t for x, t in zip(local[6:9], shift)], [x + t for x, t in zip(local[3:6], shift)]
            )
            require(
                max(abs(x - y) for x, y in zip(actual[3:9], expected[3:9])) <= 3.0e-5,
                "组件显示边界与源实体偏差超过 0.03 mm。",
            )
            expected = actual
        verify_mesh(c.mesh, expected, item["kind"], item["inner"] / 1000)
        label = key + ".SLDPRT"
        for name in ("Header2", CONFIG + "-ModelHeader", MANAGER, DISPLAY):
            require(label.encode("utf-16le") in back[name], "装配引用回读不符。")
    return data


def install(folder, source):
    # Validate the set before publishing even the first sample.
    paths = {
        "distance": "Simulation Examples/Verification",
        "drill": "api",
        "plate": "api",
        "contact": "api",
        "polyhedron": "motionstudies",
        "box": "api",
        "cylinder": "api/AdvancedMates",
        "tube": "assemblyvisualize",
        1: "routing/electrical",
        2: "api",
    }
    pending = SWOperations2025.installation(source)
    for key, (name, _) in SAMPLES.items():
        base = source if (source / name).exists() else source / paths[key]
        if key == "distance" and not (base / name).exists() and source.name.lower() == "tutorial":
            base = source.parent / paths[key]
        if key in ("plate", "contact", "drill", "distance") and not (base / name).exists():
            continue
        doc, _ = sample(base, key)
        pending[name] = doc.reconstruct()
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    for name, data in pending.items():
        target = folder / name
        if target.exists():
            require(
                not target.is_symlink() and target.read_bytes() == data,
                f"本机已有不同内容的 {name}，未覆盖。",
            )
        else:
            with target.open("xb") as file:
                file.write(data)


def embed(files, filename, history, is_set):
    import base64

    import SWArchive2025 as archive

    project = base64.b64decode(history, validate=True)
    parsed = json.loads(project)
    require(isinstance(parsed, dict) and bool(parsed.get("assembly")) == is_set)
    bundle = dict(
        version=1,
        source=history,
        geometry=archive.active_digest(files[filename]),
        references=[hashlib.sha256(f).hexdigest() for k, f in files.items() if k != filename],
    )
    recipe = json.dumps(bundle, separators=(",", ":")).encode()
    require(len(recipe) <= archive.MAX_DESIGN, "内嵌设计超过 32 MB。请单独保留完整工程。")
    data = archive.attach(files[filename], recipe)
    require(archive.get_design(data) == recipe)
    require(archive.active_digest(data) == bundle["geometry"])
    files[filename] = data


def restore(path, destination):
    import base64

    import SWArchive2025 as archive

    require(path.is_file() and path.stat().st_size < 256 * 1024 * 1024)
    data = path.read_bytes()
    manifest = json.loads(archive.get_design(data))
    require(
        manifest.get("version") == 1 and archive.active_digest(data) == manifest["geometry"],
        "文件几何或配合已更改，内嵌历史可能过期。",
    )
    hashes = manifest["references"]
    require(isinstance(hashes, list) and len(hashes) < 4095)
    for i, digest in enumerate(hashes):
        part = path.parent / ("P%05d.SLDPRT" % (i + 1))
        require(
            part.is_file()
            and not part.is_symlink()
            and part.stat().st_size < 256 * 1024 * 1024
            and hashlib.sha256(part.read_bytes()).hexdigest() == digest,
            f"{part.name} 已更改或缺失。请使用原导出目录。",
        )
    project = base64.b64decode(manifest["source"], validate=True)
    require(bool(json.loads(project).get("assembly")) == (path.suffix.lower() == ".sldasm") == bool(hashes))
    with destination.open("xb") as f:
        f.write(project)


def write(folder, dest, filename, job):
    items = job["parts"]
    is_set = job["assembly"]
    require(isinstance(is_set, bool) and len(items) > 0 and (is_set or len(items) == 1))
    require(len(items) * 8 + 23 < 0x7FFF, "组件超过 2025 短引用表容量。")
    require(dest.is_dir() and not dest.is_symlink() and not any(dest.iterdir()))
    require(
        filename == Path(filename).name
        and not re.search(r'[\x00-\x1F<>:"/\\|?*]', filename)
        and filename.lower().endswith(".sldasm" if is_set else ".sldprt"),
        "文件名含不兼容字符或扩展名不符。",
    )
    version = job.get("targetVersion", 2025)
    check_target(version, is_set, items[0])
    # Establish source identity and dependency order before resolving geometry.
    design = SWDesign2025.Plan.compile(job)
    if design:
        job = SWOperations2025.plan_job(sys.modules[__name__],folder,job,design)
        job = SWProgram2025.prepare(job, design)
    items, contacts = SWFeatures2025.plan(sys.modules[__name__], folder, job)
    if design:
        contacts = design.connections(contacts)
    labels = ["P%05d.SLDPRT" % (i + 1) for i in range(len(items))] if is_set else [filename]
    parts = [part(folder, item, is_set, name, version) for item, name in zip(items, labels)]
    files = {name: part_info[0] for name, part_info in zip(labels, parts)}
    if is_set:
        files[filename] = assembly(folder, items, parts, filename, contacts)
    if design:
        design.publish(sys.modules[__name__], files, labels, filename, folder, contacts, items)
    if job.get("history"):
        embed(files, filename, job["history"], is_set)
    if job.get("links"):
        import SWMates2025

        require(is_set)
        files["RestoreMates.swb"] = SWMates2025.generate(job["links"], parts)
    for name, data in files.items():
        with (dest / name).open("xb") as out:
            out.write(data)
    for name, data in files.items():
        require((dest / name).read_bytes() == data, "落盘后校验失败。")


if __name__ == "__main__":
    try:
        root = Path(sys.argv[1])
        if sys.argv[2] == "restore":
            restore(Path(sys.argv[3]), Path(sys.argv[4]))
        elif sys.argv[2] == "install-2024":
            install_2024(root, Path(sys.argv[3]))
        elif sys.argv[2] == "install-box-2024":
            install_box_2024(root, Path(sys.argv[3]))
        elif sys.argv[2] == "install":
            install(root, Path(sys.argv[3]))
        else:
            require(sys.argv[2] == "write")
            write(root, Path(sys.argv[3]), sys.argv[4], json.load(sys.stdin))
    except Exception as error:
        sys.exit(str(error) or "SOLIDWORKS 本机写入失败。")
