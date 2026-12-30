"""Bounded edits of one or more typed solid streams in a native part."""

import math
import struct
import zlib

import NativeDepth as nd
import NativeGeometry as ng
from NativeDepth import check, put, doubles
from NativeDimensions import solid
from NativeRecognition import LOCAL
from sldprt.blocks import find_block, read_blocks


def payload(raw, display=None):
    blocks = read_blocks(raw)
    data = {k: nd.unpack(find_block(blocks, k), 64 * 1024**2) for k in (LOCAL, nd.LW, nd.CONFIG)}
    data[nd.DISPLAY] = (
        nd.unpack(find_block(blocks, nd.DISPLAY), 128 * 1024**2) if display is None else display
    )
    return data


def encode(source, xt):
    """Preserve all original uncompressed block boundaries and the opaque transmit tag."""
    end = struct.unpack_from("<I", source, 0)[0]
    check(32 <= end <= len(source) and source[end - 4 : end] == bytes(4))
    at = 20
    offset = 0
    result = bytearray(source[:20])
    while at < end - 4:
        count, size = struct.unpack_from("<II", source, at)
        check(0 < count <= 1024 * 1024 and size and offset + count <= len(xt))
        chunk = zlib.compress(xt[offset : offset + count], 9)
        result.extend(struct.pack("<II", count, len(chunk)))
        result.extend(chunk)
        at += size + 8
        offset += count
    check(at == end - 4 and offset == len(xt))
    result.extend(bytes(4))
    struct.pack_into("<I", result, 0, len(result))
    result.extend(source[end:])
    check(ng.transmit(result, 0) == xt, "分段几何写入不完整。")
    return bytes(result)


def local_bodies(data):
    # LocalBodies stores each partition inside its own sized record.
    records = list(ng.bodies(data))
    check(0 < len(records) <= 512)
    for start, end, _ in records:
        check(start >= 14 and struct.unpack_from("<I", data, start - 5)[0] == end - start + 5)
    return records


def replace_local(data, records, edits):
    result = bytearray(data)
    for index in sorted(edits, reverse=True):
        a, b, _ = records[index]
        item = edits[index]
        struct.pack_into("<I", result, a - 5, len(item) + 5)
        result[a:b] = item
    read = local_bodies(result)
    check(len(read) == len(records))
    for i, ((a, b, _), (c, d, _)) in enumerate(zip(records, read, strict=True)):
        check(result[c:d] == (edits[i] if i in edits else data[a:b]), "重开后实体顺序或内容有变。")
    return result


def compare(before, after, volume=None, area=None, multiple=False, precise=False, selected=None):
    old, a = solid(before, multiple=multiple, precise=precise, selected=selected)
    new, b = solid(after, multiple=multiple, precise=precise, selected=selected)
    return verify(old, a, new, b, volume, area)


def verify(old, a, new, b, volume, area):
    check(
        old["faces"] == new["faces"]
        and old["edges"] == new["edges"]
        and old.get("topology") == new.get("topology"),
        "相邻面的拓扑发生变化。",
    )
    if volume is not None:
        check(
            abs(new["volume_mm3"] - old["volume_mm3"] - volume * 1e9) < max(0.0001, abs(volume) * 1e4),
            "实体体积与局部几何改动不一致。",
        )
    if area is not None:
        check(
            abs(new["area_mm2"] - old["area_mm2"] - area * 1e6) < max(0.0001, abs(area) * 10),
            "实体表面积与局部几何改动不一致。",
        )
    return old, a, new, b


def inertia_shift(mass, c):
    x, y, z = c
    return tuple(mass * v for v in (y * y + z * z, x * x + z * z, x * x + y * y, -x * y, -x * z, -y * z))


def properties(data):
    """Only update the verified configuration trailer, never user overrides."""
    for shift in (465, 469, 473):
        if len(data) < shift + 24:
            continue
        at = len(data) - shift
        x, y, z, volume, area, mass, *inertia = doubles(data, at - 24, 12)
        if (
            all(math.isfinite(v) for v in (x, y, z, volume, area, mass, *inertia))
            and 1e-14 < volume < 1
            and 1e-10 < area < 1e3
            and 1 < mass / volume < 1e6
            and max(abs(x), abs(y), abs(z)) < 100
            and min(inertia[:3]) > 0
            and max(map(abs, inertia[3:])) <= max(inertia[:3])
        ):
            yield at, (x, y, z), volume, area, mass, inertia


def mass_delta(data, changes):
    """Subtract the old selected bodies and add the new ones about the same origin.

    A multi-body part's stored mass and inertia include all the other bodies.
    Replacing those values by the properties of just the edited one loses mass.
    """
    cache = list(properties(data))
    check(len(cache) <= 1, "零件质量记录不唯一。")
    if not cache:
        return data
    at, center, volume, area, mass, inertia = cache[0]
    density = mass / volume
    moment = [x * mass for x in center]
    tensor = [u + v for u, v in zip(inertia, inertia_shift(mass, center))]
    for old, a, new, b in changes:
        for sign, body, props in ((-1, old, a), (1, new, b)):
            vol = sign * props.Mass() * 1e-9
            dm = vol * density
            c = tuple(x * 0.001 for x in props.CentreOfMass().Coord())
            mx = props.MatrixOfInertia()
            dv = tuple(
                sign * density * 1e-15 * mx.Value(i, j)
                for i, j in ((1, 1), (2, 2), (3, 3), (1, 2), (1, 3), (2, 3))
            )
            area += sign * body["area_mm2"] * 1e-6
            volume += vol
            moment = [x + dm * y for x, y in zip(moment, c)]
            tensor = [x + y + z for x, y, z in zip(tensor, dv, inertia_shift(dm, c))]
    check(volume > 0 and area > 0, "质量缓存与实体不符。")
    updated = volume * density
    center = tuple(x / updated for x in moment)
    inertia = [x - y for x, y in zip(tensor, inertia_shift(updated, center))]
    check(min(inertia[:3]) > 0 and all(math.isfinite(v) for v in (*inertia, *center)))
    buffer = bytearray(data)
    put(buffer, at - 24, *center, volume, area, updated, *inertia)
    return buffer
