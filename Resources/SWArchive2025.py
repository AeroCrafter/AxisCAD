"""Rebuild the complete 2025 stream directory when component tables grow.

The SP5 samples use a ZIP-like directory with nonstandard signatures, name
encoding and an eight byte prefix. Empty streams also own directory slots.
Keep the opaque gaps, table suffix, and original record order. The directory
is the source of addresses. Never rewrite numbers by searching the payload.
"""

import struct
import zlib


def word(buf, at):
    return struct.unpack_from("<H", buf, at)[0]


def uint(buf, at):
    return struct.unpack_from("<I", buf, at)[0]


def check(test):
    if not test:
        raise ValueError("2025 文档的偏移、长度或数据校验不一致。")


def directory(data):
    # Locate the real terminal record by validating all its references.
    for end in range(len(data) - 22, max(8, len(data) - 65558), -1):
        if data[end + 4 : end + 8] != bytes(4) or word(data, end + 20):
            continue
        count = word(data, end + 8)
        start = 8 + uint(data, end + 16)
        if not count or count != word(data, end + 10) or start + uint(data, end + 12) != end:
            continue
        pos = start
        rows = []
        for _ in range(count):
            check(pos + 46 <= end and data[pos : pos + 4] == data[start : start + 4])
            off = 8 + uint(data, pos + 42)
            n = word(data, pos + 28)
            check(off + 30 + n <= start and word(data, off + 26) == n)
            check(data[pos + 46 : pos + 46 + n] == data[off + 30 : off + 30 + n])
            check(data[pos + 16 : pos + 28] == data[off + 14 : off + 26])
            check(word(data, pos + 10) == word(data, off + 8) == 8)
            body = off + 30 + n + word(data, off + 28)
            limit = body + uint(data, pos + 20)
            check(limit <= start)
            rows.append((pos, off, body, limit))
            pos += 46 + n + word(data, pos + 30) + word(data, pos + 32)
        check(pos <= end and len({r[1] for r in rows}) == len(rows))
        return start, pos, end, rows
    raise ValueError("找不到 2025 文件的完整目录。")


def deflate(plain):
    compressor = zlib.compressobj(9, zlib.DEFLATED, -15)
    return compressor.compress(plain) + compressor.flush()


def verify(data):
    start, _, _, rows = directory(data)
    previous = 0
    for pos, off, body, limit in sorted(rows, key=lambda r: r[1]):
        check(previous <= off and limit <= start)
        previous = limit
        payload = zlib.decompress(data[body:limit], -15)
        check(zlib.crc32(payload) == uint(data, pos + 16) and len(payload) == uint(data, pos + 24))


def pack(doc, streams):
    source = doc.reconstruct()
    start, _, end, rows = directory(source)
    original = doc.streams()
    check(original.keys() == streams.keys())
    names = {chunk.offset: chunk.name for chunk in doc.chunks}
    check(names.keys() <= {r[1] for r in rows})
    # Build local records independently of the order in the central table.
    output = bytearray()
    table = bytearray(source[start:])
    previous = 0
    for pos, off, body, limit in sorted(rows, key=lambda r: r[1]):
        check(previous <= off and len(output) < 2**32)
        output.extend(source[previous:off])
        previous = limit
        struct.pack_into("<I", table, pos - start + 42, len(output) - 8)
        name = names.get(off)
        if name is None or streams[name] == original[name]:
            output.extend(source[off:limit])
            continue
        plain = streams[name]
        check(0 < len(plain) < 50_000_000)
        compressed = deflate(plain)
        size = max(len(compressed), limit - body)
        header = bytearray(source[off:body])
        values = (zlib.crc32(plain), size, len(plain))
        struct.pack_into("<III", header, 14, *values)
        struct.pack_into("<III", table, pos - start + 16, *values)
        output.extend(header)
        output.extend(compressed)
        output.extend(bytes(size - len(compressed)))
    output.extend(source[previous:start])
    struct.pack_into("<I", table, end - start + 16, len(output) - 8)
    output.extend(table)
    result = bytes(output)
    verify(result)
    return result


# Keep the model recipe private to AxisCAD. It must not masquerade as a
# SOLIDWORKS feature declaration or as a solved native mate.
DESIGN = "ThirdPtyStore/AxisCAD.Design"
MAX_DESIGN = 32 * 1024 * 1024


def named_record(data, rows, name):
    check(data[7] == 4)
    encoded = bytes(((b << 4) & 255) | (b >> 4) for b in name.encode("ascii"))
    return [r for r in rows if data[r[0] + 46 : r[0] + 46 + word(data, r[0] + 28)] == encoded]


def attach(data, recipe):
    """Add a normal private storage stream before the central directory."""
    start, stop, end, rows = directory(data)
    check(not named_record(data, rows, DESIGN))
    check(0 < len(recipe) <= MAX_DESIGN)
    name = bytes(((b << 4) & 255) | (b >> 4) for b in DESIGN.encode("ascii"))
    compressed = deflate(recipe)
    pos, off, _, _ = rows[0]
    local = bytearray(data[off : off + 30])
    index = bytearray(data[pos : pos + 46])
    sizes = (zlib.crc32(recipe), len(compressed), len(recipe))
    struct.pack_into("<IIIHH", local, 14, *sizes, len(name), 0)
    struct.pack_into("<IIIHHH", index, 16, *sizes, len(name), 0, 0)
    struct.pack_into("<I", index, 42, start - 8)
    local += name + compressed
    index += name
    footer = bytearray(data[end:])
    struct.pack_into(
        "<HHII", footer, 8, len(rows) + 1, len(rows) + 1, end - start + len(index), start - 8 + len(local)
    )
    result = b"".join((data[:start], local, data[start:stop], index, data[stop:end], footer))
    verify(result)
    return result


def get_design(data):
    rows = directory(data)[3]
    match = named_record(data, rows, DESIGN)
    if len(match) != 1:
        raise ValueError("文件中没有 AxisCAD 设计记录。")
    pos, _, body, limit = match[0]
    size = uint(data, pos + 24)
    check(0 < size <= MAX_DESIGN and limit - body <= MAX_DESIGN + 65536)
    inflater = zlib.decompressobj(-15)
    recipe = inflater.decompress(data[body:limit], size + 1)
    check(inflater.eof and len(recipe) == size and zlib.crc32(recipe) == uint(data, pos + 16))
    return recipe


def active_digest(data):
    # Detect stale Mac history after external geometry/placement edits,
    # without trusting or opening any file paths from the model.
    import hashlib

    rows = directory(data)[3]
    result = hashlib.sha256()
    for name in (
        "Contents/Config-0",
        "Contents/Config-0-Partition",
        "Config-0-FeatureBodies/LocalBodies",
        "Contents/Config-0-ResolvedFeatures",
        "Contents/Config-0-MatesList",
        "swXmlContents/COMPINSTANCETREE",
    ):
        for pos, _, body, limit in named_record(data, rows, name):
            result.update(name.encode("ascii"))
            result.update(data[body:limit])
    return result.hexdigest()
