"""Grow edited streams in directory-based native documents.

Keep original stream positions when possible. For larger replacements, move
whole records and relocate their directory entries, retaining all opaque gaps.
Read back the modified records and compare the other records byte for byte.
"""

import struct
import zlib

import NativeDepth as nd
from NativeDepth import check
from SWArchive2025 import directory
from sldprt.blocks import read_blocks


def records(raw, edits):
    for b in read_blocks(raw):
        if not b.name.startswith("ImportedComp/") and b.name in edits:
            yield b
    if any(k.startswith("ImportedComp/") for k in edits):
        from NativeFeatureReader import embedded_parts

        for b in embedded_parts(raw).values():
            if b.name in edits:
                yield b


def pack(raw, edits):
    start, _, end, rows = directory(raw)
    # Block.offset points just past the four-byte stream signature.
    blocks = list(records(raw, edits))
    requested = {b.offset - 4: b.name for b in blocks}
    check(
        len(requested) == len(edits) and set(requested.values()) == set(edits), "找不到唯一的原生数据记录。"
    )
    check(requested.keys() <= {r[1] for r in rows})
    offsets = {r[1]: r for r in rows}
    for b in blocks:
        _, _, first, last = offsets[b.offset - 4]
        check(first == b.data_offset and last == first + b.compressed)
        check(b.expanded <= 256 * 1024**2 and b.verify(), "原生记录校验失败。")
    index = bytearray(raw[start:])
    result = bytearray()
    previous = 0
    for pos, offset, first, last in sorted(rows, key=lambda row: row[1]):
        check(previous <= offset < first <= last <= start)
        result.extend(raw[previous:offset])
        previous = last
        check(8 <= len(result) < 2**32)
        struct.pack_into("<I", index, pos - start + 42, len(result) - 8)
        if offset not in requested:
            result.extend(raw[offset:last])
            continue
        name = requested[offset]
        plain = edits[name]
        check(0 < len(plain) <= 256 * 1024**2)
        payload = zlib.compress(plain, 5 if len(plain) > 1024**2 else 9, wbits=-15)
        header = bytearray(raw[offset:first])
        sizes = (zlib.crc32(plain), max(len(payload), last - first), len(plain))
        struct.pack_into("<III", header, 14, *sizes)
        struct.pack_into("<III", index, pos - start + 16, *sizes)
        result.extend(header)
        result.extend(payload)
        result.extend(bytes(sizes[1] - len(payload)))
    result.extend(raw[previous:start])
    struct.pack_into("<I", index, end - start + 16, len(result) - 8)
    result.extend(index)
    del index
    result = bytes(result)
    new_rows = directory(result)[3]
    check(len(new_rows) == len(rows))
    for old, new in zip(rows, new_rows, strict=True):
        check(result[new[1] + 30 : new[2]] == raw[old[1] + 30 : old[2]])
        if old[1] not in requested:
            check(raw[old[1] : old[3]] == result[new[1] : new[3]], "未编辑的记录发生变化。")
    correct = set()
    for b in records(result, edits):
        if b.name in edits:
            value = edits[b.name]
            check(nd.unpack(b, len(value)) == value, "重排后原生记录不一致。")
            correct.add(b.name)
    check(correct == edits.keys())
    return result
