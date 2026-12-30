"""Retriangulate a single planar strip with its directed perimeter unchanged.

Only re-index a verified planar polygon. Record lengths, normals, UV pairs and
non-zero edge identifiers belong to the source geometry, never to a new diagonal.
Use the same triangulation as a reference for the final inversion check.
"""

import math
import struct

from NativeDepth import check
from SWMotion import dot, vector


def normal(a, b, c):
    u, v = vector(b, a), vector(c, a)
    return tuple(u[i - 2] * v[i - 1] - u[i - 1] * v[i - 2] for i in range(3))


def sequence(n, offset):
    # Exterior walk of an unbroken alternating triangle strip.
    ring = [0, *range(1, n, 2), *reversed(range(2, n, 2))]
    order = [0] * n
    for i, j in zip(ring, ring[offset:] + ring[:offset]):
        order[i] = j
    return order


def topology(order):
    for j in range(1, len(order)):
        for i in range(max(0, j - 2), j):
            yield tuple(sorted((order[i], order[j])))


def alternatives(before, after):
    size = len(before)
    check(4 <= size <= 96 and len(set(before)) == len(set(after)) == size, "原轮廓顶点重合，请减小改动。")
    v = normal(*before[:3])
    norm = math.hypot(*v)
    check(norm > 1e-15)
    axis = tuple(x / norm for x in v)
    for points in (before, after):
        check(
            all(abs(dot(vector(p, points[0]), axis)) < 2.0e-8 for p in points), "不能修改非平面的三角连接。"
        )

    def minimum(order, pts):
        return min(
            (-1) ** j * dot(normal(*(pts[i] for i in order[j : j + 3])), axis) for j in range(size - 2)
        )

    check(minimum(list(range(size)), before) > 1e-15)
    orders = [sequence(size, o) for o in range(1, size)]
    score = lambda order: min(minimum(order, before), minimum(order, after))
    best = max(orders, key=score)
    check(score(best) > 1e-15, "现有面边界内没有有效的三角划分，请减小改动。")
    return best


def reorder(buf, table, vertex, edge, permutation):
    n = len(permutation)
    indices = list(range(n))
    pair_list = list(topology(indices))
    before_edges = list(topology(permutation))
    check(len(set(pair_list)) == len(set(before_edges)) == 2 * n - 3)
    for desc in (3, 5):
        at, count = table.descriptors[desc]
        check(count == 2 * (table.descriptors[1][1] - len(table.lengths)))
        p = at + 4 * (edge + 1)
        ids = struct.unpack_from(f"<{2 * n - 3}I", buf, p)
        mapping = dict(zip(pair_list, ids, strict=True))
        updated = [mapping.get(key, 0) for key in before_edges]
        check(sorted(ids) == sorted(updated), "三角重连会丢失边线标识，未修改。")
        struct.pack_into(f"<{len(updated)}I", buf, p, *updated)

    def permute(base, stride):
        pos = base + stride * vertex
        payload = bytes(buf[pos : pos + stride * n])
        check(len(payload) == stride * n)
        buf[pos : pos + stride * n] = b"".join(
            payload[i * stride : i * stride + stride] for i in permutation
        )

    for desc in (1, 2):
        start, count = table.descriptors[desc]
        check(count == table.descriptors[1][1])
        permute(start, 12)
    uv = table.end + 132
    if buf[uv : uv + 12] == struct.pack("<3I", 8, 100, 2):
        count = struct.unpack_from("<I", buf, uv + 12)[0]
        check(count in (0, table.descriptors[1][1]))
        if count:
            permute(uv + 16, 8)


def planar(before, after, tables):
    """Return the corrected display and validate every triangle, including untouched tables."""
    from NativeParameters import no_inversions

    original = bytearray(before)
    for table in tables:
        pos = 0
        edge = 0
        start, _ = table.descriptors[1]
        for count in table.lengths:
            a = start + 12 * pos
            b = a + 12 * count
            if original[a:b] != after[a:b]:
                u, v = [list(struct.iter_unpack("<3f", buf[a:b])) for buf in (original, after)]
                if any(
                    dot(normal(*u[j : j + 3]), normal(*v[j : j + 3])) <= 0
                    and math.hypot(*normal(*u[j : j + 3])) > 1e-15
                    for j in range(count - 2)
                ):
                    order = alternatives(u, v)
                    for data in (original, after):
                        reorder(data, table, pos, edge, order)
            pos += count
            edge += 2 * count - 2
    no_inversions(bytes(original), bytes(after))
    return bytes(after)
