"""In-memory Parasolid blocks from stored bodies and from mate reference curves."""

import math
import re
import struct
import zlib

from NativeDepth import check, doubles
from SWMotion import dot, scale, vector


def transmit(data, pos):
    span = struct.unpack_from("<I", data, pos)[0]
    end = pos + span
    check(32 <= span <= 64 * 1024**2 and end <= len(data) and data[end - 4 : end] == bytes(4))
    at = pos + 20
    out = bytearray()
    while at < end - 4:
        length, size = struct.unpack_from("<II", data, at)
        at += 8
        check(0 < length <= 1024**2 and 0 < size <= end - at - 4 and len(out) + length <= 64 * 1024**2)
        decoder = zlib.decompressobj()
        part = decoder.decompress(data[at : at + size], length + 1)
        check(len(part) == length and decoder.eof)
        out.extend(part)
        at += size
    check(at == end - 4 and out.startswith(b"PS"))
    return bytes(out)


def bodies(data):
    last = 0
    for marker in re.finditer(rb"\x78[\x01\x9c\xda\x5e]", data):
        start = marker.start() - 28
        if start < last:
            continue
        try:
            raw = transmit(data, start)
        except (ValueError, zlib.error, struct.error):
            continue
        last = start + struct.unpack_from("<I", data, start)[0]
        yield start, last, raw


def parse(raw):
    from sldprt2xt.parasolid import read_binary_transmit
    from sldprt2xt.builtin import base_schema
    from sldprt2xt.xt.binary import parse_nodes

    t = read_binary_transmit(raw)
    return parse_nodes(t.data, t.body_offset, base_schema(), current=None, header={})[0]


def inline_size(m, pos, end):
    if m[pos + 48 : pos + 50] != b"\x01\0":
        return 0
    size = struct.unpack_from("<I", m, pos + 50)[0]
    if not 37 <= size <= end - pos - 50 or m[pos + 54] != 0:
        return 0
    return size if struct.unpack_from("<I", m, pos + 55)[0] == size - 5 else 0


def bspline_distance(nodes, point):
    """Project onto each nonempty span of a stored non-rational spline."""
    by_id = {node.index: node.values for node in nodes}
    curves = [node.values for node in nodes if node.name == "NURBS_CURVE"]
    check(len(curves) == 1)
    n = curves[0]
    degree = n["degree"]
    check(not n["rational"] and not n["periodic"] and n["vertex_dim"] == 3 and 1 <= degree <= 8)
    flat = by_id[n["bspline_vertices"]]["vertices"]
    mult = by_id[n["knot_mult"]]["mult"]
    knots = by_id[n["knots"]]["knots"]
    check(len(flat) == n["n_vertices"] * 3 and len(flat) <= 4096)
    check(len(mult) == len(knots) and all(0 < v <= degree + 1 for v in mult))
    t = [v for v, c in zip(knots, mult) for _ in range(c)]
    check(len(t) == len(flat) // 3 + degree + 1 and t == sorted(t))
    poles = [flat[i : i + 3] for i in range(0, len(flat), 3)]

    def error(i, u):
        d = poles[i - degree : i + 1]
        for r in range(1, degree + 1):
            for j in range(degree, r - 1, -1):
                a = i - degree + j
                f = (u - t[a]) / (t[i + j - r + 1] - t[a])
                d[j] = [(1 - f) * x + f * y for x, y in zip(d[j - 1], d[j])]
        return math.dist(d[-1], point)

    best = math.inf
    for i in range(degree, len(poles)):
        if t[i] == t[i + 1]:
            continue
        lo, hi = t[i], t[i + 1]
        for _ in range(58):
            a, b = (2 * lo + hi) / 3, (lo + 2 * hi) / 3
            if error(i, a) < error(i, b):
                hi = b
            else:
                lo = a
        best = min(best, error(i, (lo + hi) / 2))
    return best


def path_distance(m, a, b, end):
    check(inline_size(m, b, end) > 0)
    pt = doubles(m, a + 32, 3)
    data = transmit(m, b + 55)
    nodes = parse(data)
    curves = [q.values for q in nodes if q.name == "CIRCLE"]
    if not curves:
        return bspline_distance(nodes, pt)
    check(len(curves) == 1)
    c = curves[0]
    axis = c["normal"]
    center = c["centre"]
    r = c["radius"]
    d = vector(pt, center)
    ends = [q.values["pvec"] for q in nodes if q.name == "POINT"]
    check(len(ends) == 2 and r > 0 and abs(math.hypot(*axis) - 1) < 1e-8)
    # Only accept the shorter arc between the two stored limits.
    check(sum(math.dist(pt, x) ** 2 for x in ends) <= math.dist(*ends) ** 2 + 1e-12)
    length = dot(axis, d)
    return math.hypot(length, math.hypot(*vector(d, scale(axis, length))) - r)


def dimension(raw, tag):
    name = tag.encode("utf-16le")
    matches = []
    for hit in re.finditer(re.escape(b"\xff\xfe\xff" + bytes([len(name) // 2]) + name), raw):
        at = hit.end()
        if (
            at + 30 <= len(raw)
            and raw[at + 8 : at + 12] == b"\xff" * 4
            and raw[at + 16 : at + 20] == b"\xff\xfe\xff\0"
        ):
            matches.append(at + 22)
    check(len(matches) == 1)
    pos = matches[0]
    value = doubles(raw, pos, 1)[0]
    check(math.isfinite(value))
    at = pos + 8
    if raw[at : at + 1] != b"\0":
        return value, None
    at += 1
    if raw[at : at + 4] == b"\xff\xff\x01\0":
        count = int.from_bytes(raw[at + 4 : at + 6], "little")
        check(raw[at + 6 : at + 6 + count] == b"moDimTolerance_c")
        at += 6 + count
    else:
        at += 2
    if raw[at : at + 8] != struct.pack("<Q", 3):
        return value, None
    upper, lower = doubles(raw, at + 8, 2)
    check(math.isfinite(upper) and math.isfinite(lower) and lower <= upper)
    return value, (value + lower, value + upper)
