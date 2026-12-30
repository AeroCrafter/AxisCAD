"""Solve active, identifiable plane and cylinder mates for a changed native leaf.

The existing bases are held fixed. Directions form a small linear system for
translation in the owning assembly. Do not suppress constraints to hide a conflict.
"""

import itertools
import math
import re
import struct
from dataclasses import dataclass
from xml.etree import ElementTree as ET

import NativeDepth as nd
import SWMotion as mo
from NativeDepth import check, doubles, near, put
from sldprt.assembly import IDENTITY, compose, rigid_transform
from sldprt.blocks import find_block, read_blocks
from SWMotion import close, dot, scale, vector

ZERO = (0.0, 0.0, 0.0)
UNIT = ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0))


def add(x, y):
    return tuple(a + b for a, b in zip(x, y))


def rotate(pose, local):
    return tuple(sum(pose[3 * j + k] * local[j] for j in range(3)) for k in range(3))


def translation(equations):
    """Orthogonalize constraint rows. Preserve the original free directions."""
    axes = []
    shift = ZERO
    for normal, distance, label in equations:
        residual = distance - dot(shift, normal)
        row = normal
        for u in axes:
            row = vector(row, scale(u, dot(row, u)))
        length = math.hypot(*row)
        if length > 1e-8:
            axis = scale(row, 1 / length)
            shift = add(shift, scale(axis, residual / length))
            axes.append(axis)
        else:
            check(abs(residual) < 1e-8, f"配合「{label}」与新尺寸冲突，未写出。")
    check(math.hypot(*shift) < 0.1, "求解位移过大。")
    for normal, distance, label in equations:
        check(abs(dot(shift, normal) - distance) < 1e-8, f"配合「{label}」未收敛。")
    return tuple(0.0 if abs(x) < 1e-12 else x for x in shift)


def mate_pair(m, record, pose):
    point, normal, poses, points = record.operand(m, pose, point_offset=177)
    # 14000 stores the solved operands directly after the two transforms.
    end = record.end
    operand = poses[-1]
    owner, _, side, _, version = struct.unpack_from("<5I", m, operand + 113)
    check(owner == record.number and side in (0, 1) and version == 14000)
    other = []
    for hit in re.finditer(re.escape(struct.pack("<I", owner)), m[record.at : end]):
        base = record.at + hit.start() - 113
        if base < record.at or base + 225 > end or base == operand:
            continue
        if (
            struct.unpack_from("<I", m, base + 121)[0] != 1 - side
            or struct.unpack_from("<I", m, base + 129)[0] != version
        ):
            continue
        v = doubles(m, base + 177, 6)
        if near(math.hypot(*v[3:]), 1) and abs(abs(dot(v[3:], normal)) - 1) < 1e-8:
            other.append(v[:3])
    check(len(other) == 1, f"无法锁定配合「{record.name}」的另一端。")
    return point, normal, other[0], poses, points


def local_change(old, new, pose, point, axis, kind):
    center = vector(point, pose[9:12])
    local = tuple(dot(center, pose[j : j + 3]) for j in (0, 3, 6))
    check(abs(abs(dot(axis, pose[6:9])) - 1) < 1e-8, "出现非轴向配合，无法仅靠平移求解。")
    changes = [0.0, 0.0, 0.0]
    if kind == "concentric" and hasattr(old, "centers"):
        holes = [i for i, y in enumerate(old.centers) if math.hypot(local[0], local[1] - y) < 1e-8]
        check(len(holes) == 1, "同心配合无法对应到原草图孔。")
        changes[1] = new.centers[holes[0]] - old.centers[holes[0]]
    if kind != "concentric":
        check(abs(local[2]) < 1e-8 or abs(local[2] - old.height) < 1e-8, "重合配合不在拉伸端面。")
        if abs(local[2] - old.height) < 1e-8:
            changes[2] = new.height - old.height
    return rotate(pose, changes)


def constraints(m, rec, pose, old, new, stored_distance=None):
    point, axis, fixed, poses, anchors = mate_pair(m, rec, pose)
    change = local_change(old, new, pose, point, axis, rec.kind)
    offset = vector(fixed, point)
    if rec.kind == "concentric":
        rows = [vector(e, scale(axis, dot(axis, e))) for e in UNIT]
    elif rec.kind == "distance":
        check(stored_distance is not None and math.isfinite(stored_distance))
        separation = dot(offset, axis)
        check(abs(abs(separation) - abs(stored_distance)) < 1e-8, "距离配合的原始值和端面位置不一致。")
        offset = vector(offset, scale(axis, math.copysign(abs(stored_distance), separation)))
        rows = [axis]
    else:
        check(rec.kind == "coincident", f"尚不能验证「{rec.name}」的定位条件。")
        rows = [axis]
    check(all(abs(dot(d, offset)) < 1e-8 for d in rows), f"原配合「{rec.name}」已存在偏差。")
    return [(d, dot(d, vector(offset, change)), rec.name) for d in rows], poses, anchors, change


@dataclass
class Solution:
    pose: tuple
    shift: tuple
    labels: list
    positions: list
    witnesses: list


def solve_leaf(s, refs, rows, label, old, new):
    pose = mo.transform(refs[label])
    connected = [r for r in rows if any(name.rstrip("/").split("/")[0] == label for name in r[5:])]
    if not connected:
        return Solution(pose, ZERO, [], [], [])
    check(
        all(
            r[4] == "active" and len(r) == 7 and r[2] in ("coincident", "concentric", "distance")
            for r in connected
        ),
        f"「{label}」包含压缩或未识别配合，无法安全重求解。",
    )
    m = s[mo.MATES]
    recs = []
    for cells in rows:
        try:
            recs.extend(mo.records(m, [cells]))
        except ValueError:
            check(cells not in connected, "未找到唯一的配合记录。")
    recs.sort(key=lambda item: item.at)
    for a, b in itertools.pairwise(recs):
        a.end = b.at
    relevant = [r for r in recs if label in r.components]
    check(len(relevant) == len(connected))
    equations, positions, witnesses = [], [], []
    for rec in relevant:
        distance = None
        if rec.kind == "distance":
            distance = float(next(c[3] for c in connected if int(c[0]) == rec.number))
        eq, poses, points, delta = constraints(m, rec, pose, old, new, distance)
        equations.extend(eq)
        positions.extend(poses)
        witnesses.extend((i, delta) for i in points)
    shift = translation(equations)
    if shift != ZERO:
        check(sorted(positions) == mo.occurrences(m, pose), "存在未识别的配合位置，不能安全移动实例。")
    return Solution(pose, shift, [r.name for r in relevant], positions, witnesses)


def pose_key(owner, ref):
    return owner, ref.get("swID"), ref.get("swName") + "-" + ref.get("swReferenceNumber")


class Plan:
    def __init__(self, paths, part, old, new):
        self.paths = {p.name.casefold(): p for p in paths}
        self.solutions = {}
        self.part = part
        self.old = old
        self.new = new
        self.checks = {}
        self.report = []
        self.active = not near(old.height, new.height) or getattr(old, "centers", None) != getattr(
            new, "centers", None
        )

    def solve(self, key):
        if key in self.solutions:
            return self.solutions[key]
        from NativeParameters import table

        owner, num, label = key
        path = self.paths.get(owner)
        check(path is not None, "无法找到保存配合的子装配原件。")
        if owner not in self.checks:
            raw = path.read_bytes()
            blocks = read_blocks(raw)
            s = {nd.TREE: nd.tree_bytes(blocks)}
            b = find_block(blocks, mo.MATES)
            rows = []
            if b:
                s[mo.MATES] = nd.unpack(b, 64 * 1024**2)
                rows = table(path, True)
                check(rows, "无法解析全部配合记录。")
            self.checks[owner] = nd.digest(raw), s, mo.references(s[nd.TREE]), rows
        _, s, refs, rows = self.checks[owner]
        check(
            label in refs and refs[label].get("swID") == num and refs[label].get("swFlexible") == "NO",
            "装配实例标识与子装配不一致。",
        )
        solution = solve_leaf(s, refs, rows, label, self.old, self.new)
        self.solutions[key] = solution
        self.report.append(
            {
                "owner": path.name,
                "name": label,
                "mates": solution.labels,
                "shiftMM": [round(v * 1000, 9) for v in solution.shift],
            }
        )
        return solution

    def apply(self, path, raw, tree, target, display, changes):
        if not self.active:
            return
        models = {m.get("id"): m for m in tree.findall("./{*}swModelList/{*}swModel")}
        files = nd.tree_files(tree)
        configs = tree.findall("./{*}swConfigurationList/{*}swConfiguration")
        check(len(configs) == 1 and configs[0].get("swID") == "0")
        root = configs[0].get("swModelRef")
        local = path.name.casefold()
        blocks = read_blocks(raw)
        updated = {}
        ancestors = set()
        visited = 0

        def walk(mid, parent, stack):
            nonlocal visited
            check(len(stack) < 25 and mid not in stack and mid in models)
            model = models[mid]
            for ref in model.findall("{*}swReference"):
                if ref.get("swSuppressed") == "YES":
                    continue
                visited += 1
                check(visited <= 30000)
                child = ref.get("swModelRef")
                if child != target and (child not in models or not models[child].findall("{*}swReference")):
                    continue
                mat, _ = rigid_transform(ref.get("swTransform"))
                world = compose(mat, parent)
                if child != target:
                    walk(child, world, stack | {mid})
                    continue
                key = pose_key(files[model.get("swFileRef")], ref)
                if mid != root:
                    ancestors.add(key[2])
                solution = self.solve(key)
                if solution.shift == ZERO:
                    continue
                check(close(solution.pose, mo.transform(ref)), "父子装配的原始变换不符。")
                vals = list(mat)
                vals[12:15] = add(vals[12:15], solution.shift)
                future = compose(vals, parent)
                matching = tuple(world[:3] + world[4:7] + world[8:11] + world[12:16])
                indexes = mo.occurrences(display, matching)
                check(len(indexes) == 1, "不能唯一定位实例的显示变换。")
                put(changes[nd.DISPLAY], indexes[0] + 72, *future[12:15])
                ident = ref.get("id")
                updated[ident] = " ".join(format(q, ".17g") for q in vals)
                if mid == root:
                    sha, s, _, _ = self.checks[local]
                    check(nd.digest(raw) == sha)
                    config = changes.setdefault(
                        nd.CONFIG, bytearray(nd.unpack(find_block(blocks, nd.CONFIG), 64 * 1024**2))
                    )
                    inds = mo.occurrences(config, solution.pose)
                    check(len(inds) == 1, "不能定位唯一的配置变换。")
                    put(config, inds[0] + 72, *vals[12:15])
                    m = changes.setdefault(mo.MATES, bytearray(s[mo.MATES]))
                    for at in solution.positions:
                        put(m, at + 72, *vals[12:15])
                    for at, delta in solution.witnesses:
                        put(m, at, *add(doubles(m, at, 3), add(delta, solution.shift)))

        walk(root, IDENTITY, set())
        if ancestors and find_block(blocks, mo.MATES):
            from NativeParameters import table

            # A mate in this parent can also constrain the nested leaf.
            # Its equations are outside the owning assembly's coordinate system.
            for row in table(path, True):
                for operand in row[5:]:
                    chain = operand.rstrip("/").split("/")
                    check(
                        not ancestors.intersection(chain[1:]),
                        f"上层装配的配合「{row[1]}」也引用了此零件，无法单独求解。",
                    )
        if not updated:
            return
        for ref in tree.iter():
            if ref.tag.endswith("}swReference") and ref.get("id") in updated:
                ref.set("swTransform", updated[ref.get("id")])

        def replace(match):
            item = match[0]
            ident = re.search(rb'\bid="([0-9]+)"', item)
            if not ident or ident[1].decode() not in updated:
                return item
            return re.sub(
                rb'swTransform="[^"]*"', b'swTransform="' + updated[ident[1].decode()].encode() + b'"', item
            )

        xml = re.sub(rb"<swReference\s[^>]*>", replace, changes[nd.TREE])
        check(ET.tostring(ET.fromstring(xml)) == ET.tostring(tree), "装配实例回读失败。")
        changes[nd.TREE] = xml
        if mo.MATES in changes:
            # Reconstruct equations against the new operand and its fixed
            # counterpart. Re-solving must return zero translation.
            _, _, _, rows = self.checks[local]
            refs = mo.references(xml)
            for key, sol in self.solutions.items():
                if key[0] == local and sol.shift != ZERO:
                    check(
                        solve_leaf(changes, refs, rows, key[2], self.new, self.new).shift == ZERO,
                        "配合复算未收敛。",
                    )

    def verify(self, folder):
        from NativeParameters import table

        for key, (sha, _, _, rows) in self.checks.items():
            source = self.paths[key]
            check(nd.digest(source.read_bytes()) == sha, "保存期间装配原件已变化。")
            if rows:
                check(table(folder / source.name, True) == rows, "配合标识或状态变化。")
