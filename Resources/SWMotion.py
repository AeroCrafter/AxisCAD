"""Single-axis solver for a leaf with one cylindrical and one planar mate."""

import math
import struct
from dataclasses import dataclass
from xml.etree import ElementTree as ET

from sldprt.assembly import rigid_transform
from SWProfile import require

CFG = "Contents/Config-0"
DISPLAY = "Contents/DisplayLists"
MATES = CFG + "-MatesList"
TREE = "swXmlContents/COMPINSTANCETREE"


def vector(a, b):
    return tuple(p - q for p, q in zip(a, b, strict=True))


def dot(a, b):
    return sum(p * q for p, q in zip(a, b, strict=True))


def scale(axis, d):
    return tuple(t * d for t in axis)


def close(a, b):
    return math.dist(a, b) < 1e-9


def occurrences(data, pose):
    # XML serialisation rounds the low mantissa bits. Verify the full 13 doubles.
    axis = max(range(9, 12), key=lambda k: abs(pose[k]))
    require(abs(pose[axis]) > 1e-10)
    token = struct.pack("<d", pose[axis])[-5:]
    found = []
    start = 0
    while (pos := data.find(token, start)) >= 0:
        at = pos - axis * 8 - 3
        if 0 <= at <= len(data) - 104 and close(
            struct.unpack_from("<13d", data, at), pose
        ):
            found.append(at)
        start = pos + 1
    return found


def references(tree):
    root = ET.fromstring(tree)
    configs = root.findall("./{*}swConfigurationList/{*}swConfiguration")
    require(
        len(configs) == 1 and configs[0].get("swID") == "0", "仅支持一个已解析配置。"
    )
    model = next(
        m
        for m in root.findall("./{*}swModelList/{*}swModel")
        if m.get("id") == configs[0].get("swModelRef")
    )
    refs = {}
    for r in model.findall("./{*}swReference"):
        if r.get("swSuppressed") != "NO" or r.get("swFlexible") != "NO":
            continue
        name = r.get("swName") + "-" + r.get("swReferenceNumber")
        require(name not in refs, "装配实例名重复。")
        refs[name] = r
    return refs


def transform(r):
    mat, _ = rigid_transform(r.get("swTransform"))
    return tuple(mat[:3] + mat[4:7] + mat[8:11] + mat[12:16])


@dataclass
class Record:
    number: int
    name: str
    kind: str
    suppressed: bool
    components: tuple
    at: int
    end: int = 0

    def operand(self, data, pose, *, point_offset=181):
        positions = [i + self.at for i in occurrences(data[self.at : self.end], pose)]
        require(len(positions) == 3 and positions[2] - positions[1] == 108)
        first, _, current = positions
        # One placement at selection and a pair in the solved operand. The ID
        # in the operand must refer back to this specific mate.
        require(
            current + 237 <= self.end
            and struct.unpack_from("<I", data, current + 113)[0] == self.number
        )
        origin = current + point_offset
        point = struct.unpack_from("<3d", data, origin)
        axis = struct.unpack_from("<3d", data, origin + 24)
        require(math.isclose(math.hypot(*axis), 1, abs_tol=1e-8))
        selections = []
        for offset in range(first + 104, min(positions[1] - 48, first + 768)):
            if close(struct.unpack_from("<6d", data, offset), point + axis):
                selections.append(offset)
        require(1 <= len(selections) <= 2)
        return point, axis, positions, [origin, *selections]


def records(m, rows):
    results = []
    for cells in rows:
        number, name, kind, _, state, *paths = cells
        encoded = name.encode("utf-16le")
        if not name or len(name) > 250:
            continue
        marker = b"\xff\xfe\xff" + bytes([len(encoded) // 2]) + encoded
        start = m.find(marker)
        if start < 0 or m.find(marker, start + 1) >= 0:
            continue
        at = start + len(marker)
        if at + 44 > len(m) or struct.unpack_from("<I", m, at + 8)[0] != int(number):
            continue
        if m[at + 16 : at + 20] != bytes.fromhex("fffeff00"):
            continue
        flag, _, revision = struct.unpack_from("<III", m, at + 32)
        if (
            flag not in (0, 1)
            or state != ("suppressed" if flag else "active")
            or revision < 101
        ):
            continue
        results.append(
            Record(
                int(number),
                name,
                kind,
                bool(flag),
                tuple(x.rstrip("/") for x in paths),
                at,
            )
        )
    results.sort(key=lambda r: r.at)
    require(len(results) == len(rows) > 0, "部分配合记录无法唯一定位，已停用装配修改。")
    for index, r in enumerate(results):
        r.end = results[index + 1].at if index + 1 < len(results) else len(m)
    return results


@dataclass
class Slide:
    face: Record
    cylinder: Record
    name: str
    axis: tuple
    gap: float
    placements: list
    points: list
    ref: object
    config: int
    display: int

    def info(self):
        return {
            "id": self.face.number,
            "name": self.face.name,
            "guide": self.cylinder.name,
            "moving": self.name,
            "axis": self.axis,
            "gap": round(1000 * self.gap, 8),
            "released": self.face.suppressed,
        }

    def solve(self, s, mm):
        require(
            type(mm) in (float, int) and math.isfinite(mm) and 0 <= mm <= 1000,
            "轴向间隙须为 0 至 1000 mm。",
        )
        gap = mm / 1000
        require(gap == 0 or gap >= 1e-7, "间隙太小。")
        # Only the translation along the common axis is free. Zero restores
        # coincidence. A positive gap is a free placement, not a distance mate.
        delta = scale(self.axis, gap - self.gap)
        changes = {k: bytearray(s[k]) for k in (MATES, CFG, DISPLAY)}
        struct.pack_into("<I", changes[MATES], self.face.at + 32, int(gap != 0))
        old = transform(self.ref)[9:12]
        new = tuple(x + y for x, y in zip(old, delta))
        for key, indices in [
            (CFG, [self.config]),
            (DISPLAY, [self.display]),
            (MATES, self.placements),
        ]:
            for at in indices:
                require(close(struct.unpack_from("<3d", changes[key], at + 72), old))
                struct.pack_into("<3d", changes[key], at + 72, *new)
        for at in self.points:
            point = struct.unpack_from("<3d", s[MATES], at)
            struct.pack_into(
                "<3d", changes[MATES], at, *(p + d for p, d in zip(point, delta))
            )
        raw = self.ref.get("swTransform")
        values = raw.split()
        require(len(values) == 16)
        values[12:15] = [format(q, ".17g") for q in new]
        key = b'swTransform="' + raw.encode() + b'"'
        require(s[TREE].count(key) == 1, "装配实例变换不唯一。")
        changes[TREE] = s[TREE].replace(
            key, b'swTransform="' + " ".join(values).encode() + b'"'
        )
        return {k: bytes(v) for k, v in changes.items()}


def slide(s, refs, moving, face, cylinder):
    fixed = next(name for name in face.components if name != moving)
    require(
        fixed in refs
        and set(cylinder.components) == {moving, fixed}
        and not cylinder.suppressed
    )
    m = s[MATES]
    lhs, rhs = transform(refs[fixed]), transform(refs[moving])
    pa, na, _, _ = face.operand(m, lhs)
    pb, nb, poses, pts = face.operand(m, rhs)
    ca, ua, _, _ = cylinder.operand(m, lhs)
    cb, ub, axisposes, axispts = cylinder.operand(m, rhs)
    require(
        close(na, scale(nb, -1))
        and abs(abs(dot(na, ua)) - 1) < 1e-8
        and abs(abs(dot(ua, ub)) - 1) < 1e-8
    )
    offset = vector(cb, ca)
    require(close(offset, scale(na, dot(offset, na))), "轴心未对齐。")
    gap = dot(vector(pb, pa), na)
    require(
        math.isfinite(gap) and gap >= -1e-8 and (face.suppressed or abs(gap) < 1.0e-8)
    )
    require(sorted(poses + axisposes) == occurrences(m, rhs))
    [config] = occurrences(s[CFG], rhs)
    [display] = occurrences(s[DISPLAY], rhs)
    return Slide(
        face,
        cylinder,
        moving,
        na,
        max(0, gap),
        poses + axisposes,
        pts + axispts,
        refs[moving],
        config,
        display,
    )


def inspect(s, rows):
    refs = references(s[TREE])
    recs = records(s[MATES], rows)
    links = {}
    for r in recs:
        for path in r.components:
            links.setdefault(path.split("/")[0], []).append(r)
    result = {}
    for name, rs in links.items():
        if len(rs) != 2 or name not in refs or any(len(r.components) != 2 for r in rs):
            continue
        face, cyl = sorted(rs, key=lambda r: r.kind)
        if (face.kind, cyl.kind) != ("coincident", "concentric"):
            continue
        # Never infer the moving body when both ends have equal constraint sets.
        if not any(len(links.get(other, [])) > 2 for other in face.components):
            continue
        try:
            item = slide(s, refs, name, face, cyl)
        except (ValueError, KeyError, StopIteration, struct.error):
            continue
        result[face.number] = item
    return result
