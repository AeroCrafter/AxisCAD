"""Read SOLIDWORKS display attributes locally. Coordinates stay in metres on disk.

Each mesh stores one section per material with parallel position, normal,
optional UV and strip-length arrays. Keep the original strip vertices: welding
coincident vertices destroys both CAD creases and texture seams.
"""
from collections import defaultdict
from pathlib import Path
from itertools import islice
import re
import struct
from typing import NamedTuple

from sldprt.savedmesh import iter_tables


_STRING = b"\xff\xfe\xff"
_PROPERTY = b"\x01\0\0\0\xff\xff\xff\xff"
_UV = struct.pack("<3I", 8, 100, 2)
_BODY = b"uoBodyPropInfo_c"
# Visibility, shaded display mode, three status flags and an archive name.
_BODY_STATE = re.compile(rb"([\0\1])\0{3}\x06\0{3}[\0\1]\0{3}[\0\1]\0{7}\xff\xfe\xff")
_HIDDEN = object()


def strings(data, start=0, end=None):
    """Length-prefixed UTF-16 archive strings, including extended lengths."""
    end = len(data) if end is None else end
    at = data.find(_STRING, start, end)
    while at >= 0 and at + 6 <= end:
        pos = at + 4
        n = data[pos-1]
        if n == 255:
            n = int.from_bytes(data[pos:pos+2], "little")
            pos += 2
        stop = pos + 2*n
        if 0 < n <= 4096 and stop <= end:
            yield at, stop, data[pos:stop].decode("utf-16le", "replace")
        at = data.find(_STRING, at + 3, end)



def saved_lights(data):
    """Read the standard light list at the head of a saved DisplayLists block."""
    ambient = b"moAmbientLight_c"
    directional = b"moDirectionLight_c"
    stop = min(len(data), 2 * 1024**2)
    start = data.find(ambient, 0, stop)
    first = data.find(directional, 0, stop)
    if not (0 <= start < first):
        return []

    def lamp(at, is_directional):
        if at+44 > stop:
            raise ValueError
        ambient_power, diffuse, _, rgb, _, _, _, enabled = struct.unpack_from("<3d5I", data, at)
        power = diffuse if is_directional else ambient_power
        if not 0 <= power <= 1 or rgb > 0xffffff or enabled not in (0, 1):
            raise ValueError
        pos = at + 44
        for _ in range(2):
            if not data.startswith(_STRING, pos) or pos+4 > stop or data[pos+3] == 255:
                raise ValueError
            pos += 4 + 2*data[pos+3]
        # Fixed lighting flags and object ID follow the two localized names.
        pos += 40
        direction = None
        if is_directional:
            direction = struct.unpack_from("<3d", data, pos)
            if not 1e-12 < sum(x*x for x in direction) < 1e12:
                raise ValueError
            pos += 32
        if enabled and power:
            lights.append(dict(intensity=power, color=rgb, direction=direction))
        return pos

    lights = []
    try:
        lamp(start + len(ambient), False)
        pos = lamp(first + len(directional), True)
        # Repeated CArchive class tags replace the full class name.
        tag = data[pos:pos+2]
        if len(tag)==2 and tag[1]==0x80:
            for _ in range(7):
                if data[pos:pos+2] != tag:
                    break
                pos = lamp(pos+2, True)
    except (ValueError, struct.error):
        return []
    return lights


class Paint(NamedTuple):
    rgb: str
    specular: float = 0.5
    gloss: float = 0.3
    transparency: float = 0
    emission: float = 0
    texture: str = ""
    normal: str = ""
    tile: tuple = ()


def read_paint(data, start, end):
    # moVisualProperties_c begins with three COLORREFs, two strings,
    # then ambient, diffuse, specular, shininess, transparency and emission.
    if start + 68 > end or data[start+3] or not data.startswith(_STRING, start+12):
        return None
    pos = start + 12
    for _ in range(2):
        if not data.startswith(_STRING, pos) or pos+4 > end:
            return None
        n = data[pos+3]
        pos += 4
        if n == 255:
            n = int.from_bytes(data[pos:pos+2], "little")
            pos += 2
        pos += 2*n
    if pos+48 > end:
        return None
    values = struct.unpack_from("<6d", data, pos)
    if not all(0 <= x <= 1 for x in values):
        return None
    texture = normal = ""
    tile = ()
    for _, stop, path in strings(data, pos+48, min(pos+2048, end)):
        leaf = path.replace("\\", "/").rsplit("/", 1)[-1]
        if leaf.lower().endswith((".jpg", ".jpeg", ".png")):
            texture = leaf
        elif leaf.lower().endswith(".dds"):
            normal = leaf
            if stop+76 <= end:
                size = struct.unpack_from("<2f", data, stop+68)
                if all(0.00001 <= x <= 100 for x in size):
                    tile = tuple(round(x*1000, 5) for x in size)
    return Paint(data[start:start+3].hex(), *values[2:], texture, normal, tile)


def _property(data, at, end):
    # A CArchive object is either inline (class tag) or a shared object
    # number. Large assemblies switch to 32-bit references past 0x7ffe.
    tag = int.from_bytes(data[at:at+2], "little")
    if tag == 0x7fff:
        return int.from_bytes(data[at+2:at+6], "little")
    if tag & 0x8000:
        return read_paint(data, at+2, end)
    return tag


def face_paints(data, tables, shared):
    """Resolve face overrides, then body and part defaults, in archive order."""
    result, body = [], []
    part = None
    body_class = None
    for k, table in enumerate(tables):
        end = tables[k+1].start if k+1 < len(tables) else len(data)
        # The UV descriptor (when present) follows the six strip arrays.
        # Skip its payload so a texture coordinate cannot look like a tag.
        start = table.end
        if data.startswith(_UV, start+132) and start+148 <= end:
            count = struct.unpack_from("<I", data, start+144)[0]
            if count in (0, table.descriptors[1][1]):
                start += 148 + 8*count
        markers = [m.end() for m in _PROPS.finditer(data, start, end)]
        face = None
        last = k+1 == len(tables)
        # A new body starts with a body class tag, face count and face tag.
        boundary = last or data[end-13:end-12] == b"\x80"
        body_paint = None
        hidden = False
        for idx, at in enumerate(markers):
            limit = markers[idx+1]-8 if idx+1 < len(markers) else end
            tag = data[at:at+2]
            if tag == b"\xff\xff" and data.startswith(_BODY, at+6):
                body_at = at+6+len(_BODY)
            elif boundary and len(tag)==2 and tag[1]==0x80 and (
                tag == body_class or (body_class is None and not data.startswith(_STRING, at+14))
            ):
                body_at = at+2
                body_class = tag
            else:
                value = _property(data, at, limit)
                if idx == 0:
                    face = value
                elif last and isinstance(value, Paint):
                    part = value
                continue
            status = _BODY_STATE.search(data, body_at, limit)
            if status:
                hidden = status[1] == b"\0"
            body_paint = _property(data, body_at, limit)
            boundary = True
        body.append(face)
        if boundary:
            # The first inline instance introduces a shared appearance.
            # Bind only an unambiguous repeated ID within this body.
            refs = {x for x in body if isinstance(x, int) and x > 2}
            if isinstance(body[0], Paint) and len(refs)==1:
                shared.setdefault(next(iter(refs)), body[0])
            if isinstance(body_paint, int):
                body_paint = shared.get(body_paint)
            for item in body:
                if isinstance(item, int):
                    item = shared.get(item)
                result.append(_HIDDEN if hidden else (item or body_paint))
            body.clear()
    return [color or part for color in result]


_PROPS = re.compile(re.escape(_PROPERTY))


class Textures:
    """Only resolve leaf names in local model and explicitly supported folders."""
    def __init__(self, parent, library, output):
        self.roots = [parent, library, Path.home() / "Library/Application Support/AxisCAD/Textures"]
        self.output = output
        self.loaded = {}
        self.missing = []
        self.remaining = 96 * 1024**2

    def get(self, name):
        if not name:
            return None
        key = name.casefold()
        if key not in self.loaded:
            self.loaded[key] = self._copy(name)
            if self.loaded[key] is None:
                self.missing.append(name)
        return self.loaded[key]

    def _copy(self, name):
        if (len(self.loaded) >= 128 or len(name)>255 or name.startswith(".")
                or any(c in name for c in "/\\:\x00")
                or not name.lower().endswith((".dds", ".png", ".jpg", ".jpeg"))):
            return None
        for root in self.roots:
            if not root:
                continue
            try:
                path = root / name
                if not path.exists() and root.is_dir():
                    matches = [p for p in root.iterdir() if p.name.casefold() == name.casefold()]
                    if len(matches)!=1:
                        continue
                    path = matches[0]
                if path.is_symlink() or not path.is_file():
                    continue
                limit = min(self.remaining, 32 * 1024**2)
                if path.stat().st_size > limit:
                    continue
                with path.open("rb") as f:
                    data = f.read(limit+1)
                if not data or len(data)>limit:
                    continue
                filename = f"map-{len(self.loaded)}" + path.suffix.lower()
                (self.output / filename).write_bytes(data)
                self.remaining -= len(data)
                return filename
            except OSError:
                continue
        return None


def pack_display(data, bounds, shared, textures):
    """Validate positions against the saved local frame before using the cache."""
    tables = list(islice(iter_tables(data), 100_001))
    if not tables or len(tables)>100_000 or not all(t.has_normals for t in tables):
        return None
    triangles = sum(t.triangles for t in tables)
    count = sum(t.descriptors[1][1] for t in tables)
    if not 0 < triangles <= 2_000_000 or count > 4_000_000:
        return None
    raw = memoryview(data)
    grouped = defaultdict(list)
    local = shared.copy()
    paints = face_paints(data, tables, local)
    visible = [(t, p) for t, p in zip(tables, paints, strict=True) if p is not _HIDDEN]
    if not visible:
        return None
    if bounds:
        for table, _ in visible:
            off, n = table.descriptors[1]
            xyz = raw[off:off+12*n].cast("f")
            for axis in range(3):
                values = xyz[axis::3]
                if not (min(values) >= bounds[axis]-0.0002 and max(values) <= bounds[axis+3]+0.0002):
                    return None
    triangles = sum(t.triangles for t, _ in visible)
    count = sum(t.descriptors[1][1] for t, _ in visible)
    for table, paint in visible:
        n = table.descriptors[1][1]
        uv = table.end+132
        has_uv = (paint is not None and bool(paint.texture or paint.normal)
                  and data.startswith(_UV, uv) and uv+16+8*n <= len(data)
                  and struct.unpack_from("<I", data, uv+12)[0] == n)
        grouped[paint, has_uv].append(table)
    if len(grouped)>1024:
        return None
    output = bytearray()
    groups = []
    for (paint, uv), batch in grouped.items():
        group = dict(vertices=sum(t.descriptors[1][1] for t in batch),
                     strips=sum(len(t.lengths) for t in batch), uv=uv)
        if paint:
            group.update(paint._asdict())
            group.update(texture=textures.get(paint.texture), normal=textures.get(paint.normal))
        # Descriptor 3 has a header and the first edge, then two
        # edge IDs per new vertex. Zero IDs are internal diagonals.
        group["edges"] = all(t.descriptors[3][1] == 2*(t.descriptors[1][1]-len(t.lengths))
                             for t in batch)
        groups.append(group)
        for desc in (1, 2):
            for t in batch:
                offset, n = t.descriptors[desc]
                output.extend(raw[offset:offset+12*n])
        if uv:
            for t in batch:
                offset = t.end+148
                output.extend(raw[offset:offset+8*t.descriptors[1][1]])
        for t in batch:
            offset, n = t.descriptors[0]
            output.extend(raw[offset:offset+4*n])
        if group["edges"]:
            for t in batch:
                offset, n = t.descriptors[3]
                output.extend(raw[offset:offset+4*n])
    shared.update(local)
    return output, dict(vertices=count, triangles=triangles, groups=groups)
