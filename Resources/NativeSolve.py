"""Rebuild native assembly positions after a change to a part or its linked features.

The existing bases are held fixed. Solve children before their parents.
Only modify identified transforms, affected faces and their selection points.
"""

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
    if hasattr(old, "displacement"):
        normal = tuple(dot(axis, pose[j : j + 3]) for j in (0, 3, 6))
        return rotate(pose, old.displacement(new, local, normal, kind))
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


@dataclass
class Solution:
    pose: tuple
    shift: tuple
    labels: list
    positions: list
    witnesses: list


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
        self.gears = []
        self.required_caches = set()
        self.written_caches = set()
        self.face_solver = hasattr(old, "displacement")
        self.active = (
            self.face_solver
            or not near(old.height, new.height)
            or getattr(old, "centers", None) != getattr(new, "centers", None)
        )

        self.groups = {}
        self.checked_poses = set()
        self.parent_changes = {}
        self.transmitted = {}
        self.prepare()

    def prepare(self):
        from NativeMateGraph import inherited, network, read_joints

        owners = {}
        from NativeParameters import table

        for owner, path in self.paths.items():
            if path.suffix.casefold() != ".sldasm":
                continue
            raw = path.read_bytes()
            blocks = read_blocks(raw)
            block = find_block(blocks, mo.MATES)
            if not block and not self.active:
                continue
            if not find_block(blocks, nd.TREE):
                continue
            tree = nd.tree_bytes(blocks)
            s = {nd.TREE: tree}
            rows = []
            if block:
                m = nd.unpack(block, 64 * 1024**2)
                if len(m) == 6 and m[4:] == bytes(2):
                    self.groups[owner] = []
                else:
                    s[mo.MATES] = m
                    rows = table(path, True)
                    check(rows, "无法读取配合记录，未修改装配。")
                    self.groups[owner] = read_joints(m, rows, tree)
            root = ET.fromstring(tree)
            files = nd.tree_files(root)
            key = self.part.name.casefold()
            if not self.active or key not in files.values():
                self.checks[owner] = nd.digest(raw), s, {}, rows
                continue
            refs = mo.references(tree)
            self.checks[owner] = nd.digest(raw), s, refs, rows
            models = {
                i.get("id"): files.get(i.get("swFileRef"))
                for i in root.findall("./{*}swModelList/{*}swModel")
            }
            direct = {
                k: r for k, r in refs.items() if models.get(r.get("swModelRef"), "").endswith(".sldprt")
            }
            drivers = {k for k, r in direct.items() if models.get(r.get("swModelRef")) == key}
            if self.face_solver:
                # Constrain the surrounding network only where an actual
                # selected plane or centre line moved. Unchanged mates still
                # participate as constraints and are checked on readback.
                moving = set()
                for joint in self.groups.get(owner, []):
                    if joint.status != "verified":
                        continue
                    for i, name in enumerate(joint.paths):
                        if name not in drivers:
                            continue
                        shift = local_change(
                            self.old,
                            self.new,
                            mo.transform(direct[name]),
                            joint.points[i],
                            joint.axes[i],
                            joint.kind,
                        )
                        if math.hypot(*shift) > 1e-12:
                            moving.add(name)
                drivers = moving
            owners[owner] = (root, direct, drivers)
        # Solve child assemblies before every parent that instantiates them.
        ordered = []
        while owners:
            ready = [
                key
                for key, (tree, _, _) in owners.items()
                if not (set(nd.tree_files(tree).values()) - {key}).intersection(owners)
            ]
            check(ready, "子装配引用形成环。")
            for key in ready:
                ordered.append((key, *owners.pop(key)))
        for owner, root, direct, drivers in ordered:
            path = self.paths[owner]
            _, s, refs, _ = self.checks[owner]
            joints = self.groups.get(owner, [])
            data = s.get(mo.MATES, b"")
            deltas, updates = inherited(root, data, joints, self.solutions, self.part.name.casefold())
            if not drivers and not deltas:
                continue
            if deltas:
                self.transmitted[owner] = deltas
                self.parent_changes[owner] = updates
            solved = network(data, direct, joints, drivers, self.old, self.new, deltas)
            reported = set()
            for label, sol in sorted(solved.items()):
                self.solutions[pose_key(owner, refs[label])] = sol
                self.report.append(
                    {
                        "owner": path.name,
                        "name": label,
                        "mates": [x for x in sol.labels if x not in reported],
                        "shiftMM": [round(v * 1000, 9) for v in sol.shift],
                    }
                )
                reported.update(sol.labels)

        if self.face_solver and not self.solutions:
            self.active = False

    def summary(self):
        from NativeMateGraph import digest_report

        return digest_report(self.groups)

    def apply(self, path, raw, tree, target, display, changes):
        if not self.active:
            return
        from NativeMateGraph import position_offsets

        models = {m.get("id"): m for m in tree.findall("./{*}swModelList/{*}swModel")}
        files = nd.tree_files(tree)
        configs = tree.findall("./{*}swConfigurationList/{*}swConfiguration")
        check(len(configs) == 1 and configs[0].get("swID") == "0")
        root = configs[0].get("swModelRef")
        local = path.name.casefold()
        blocks = read_blocks(raw)
        updated = {}
        ancestors = set()
        if local in self.parent_changes:
            data = bytearray(self.checks[local][1][mo.MATES])
            for at, delta in self.parent_changes[local].items():
                put(data, at, *add(doubles(data, at, 3), delta))
            changes[mo.MATES] = data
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
                key = pose_key(files[model.get("swFileRef")], ref)
                affected = key in self.solutions
                if self.face_solver and child == target and not affected:
                    continue
                if (
                    child != target
                    and not affected
                    and (child not in models or not models[child].findall("{*}swReference"))
                ):
                    continue
                mat, _ = rigid_transform(ref.get("swTransform"))
                world = compose(mat, parent)
                if child != target and not affected:
                    walk(child, world, stack | {mid})
                    continue
                check(affected and ref.get("swFlexible") == "NO", "引用标识不一致或子装配为柔性，未写出。")
                if mid != root:
                    ancestors.add(key[2])
                solution = self.solutions[key]
                if mid == root:
                    self.checked_poses.add(key)
                    if solution.witnesses:
                        m = changes.setdefault(mo.MATES, bytearray(self.checks[local][1][mo.MATES]))
                        for at, delta in solution.witnesses:
                            put(m, at, *add(doubles(m, at, 3), add(delta, solution.shift)))
                if solution.shift == ZERO:
                    continue
                check(close(solution.pose, mo.transform(ref)), "父子装配的原始变换不符。")
                vals = list(mat)
                vals[12:15] = add(vals[12:15], solution.shift)
                future = compose(vals, parent)
                matching = tuple(world[:3] + world[4:7] + world[8:11] + world[12:16])
                indexes = position_offsets(display, matching, nd.DISPLAY)
                check(len(indexes) == 1, "不能唯一定位实例的显示变换。")
                put(changes[nd.DISPLAY], indexes[0], *future[12:15])
                ident = ref.get("id")
                updated[ident] = " ".join(format(q, ".17g") for q in vals)
                if mid == root:
                    sha, s, _, _ = self.checks[local]
                    check(nd.digest(raw) == sha)
                    config = changes.setdefault(
                        nd.CONFIG, bytearray(nd.unpack(find_block(blocks, nd.CONFIG), 64 * 1024**2))
                    )
                    inds = position_offsets(config, solution.pose, nd.CONFIG)
                    check(len(inds) == 1, "不能定位唯一的配置变换。")
                    put(config, inds[0], *vals[12:15])
                    m = changes.setdefault(mo.MATES, bytearray(s[mo.MATES]))
                    for at in solution.positions:
                        put(m, at, *vals[12:15])

        walk(root, IDENTITY, set())
        if ancestors and find_block(blocks, mo.MATES):
            # A mate in this parent can also constrain the nested leaf.
            # Its equations are outside the owning assembly's coordinate system.
            for joint in self.groups.get(local, []):
                if joint.status in ("suppressed", "inactive", "folder"):
                    continue
                row = joint.row
                for operand in row[5:]:
                    chain = operand.rstrip("/").split("/")
                    if row[4] == "suppressed" or operand.rstrip("/") in self.transmitted.get(local, {}):
                        continue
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

    def verify(self, folder):
        from NativeMateGraph import read_joints
        from NativeParameters import table

        check(self.required_caches <= self.written_caches, "未能验证子装配的零件显示记录。")
        check(set(self.solutions) == self.checked_poses, "部分需联动的实例没有保存。")
        for key, (sha, original, _, rows) in self.checks.items():
            source = self.paths[key]
            check(nd.digest(source.read_bytes()) == sha, "保存期间装配原件已变化。")
            if rows:
                from NativeGears import verify

                self.gears.extend(verify(key, self.paths, folder, self.groups[key]))
                result = (folder / source.name).read_bytes()
                if nd.digest(result) == sha:
                    continue
                back = read_blocks(result)
                block = find_block(back, mo.MATES)
                data = nd.unpack(block, 64 * 1024**2)
                if data == original[mo.MATES]:
                    continue
                actual = mo.references(nd.tree_bytes(back))
                for ident, sol in self.solutions.items():
                    if ident[0] != key or sol.shift == ZERO:
                        continue
                    target = add(sol.pose[9:12], sol.shift)
                    check(
                        close(mo.transform(actual[ident[2]])[9:12], target),
                        "联动后的配合位置与实例位置不一致。",
                    )
                    check(all(close(doubles(data, i, 3), target) for i in sol.positions), "配合位置未同步。")
                check(table(folder / source.name, True) == rows, "配合标识或状态变化。")
                after = read_joints(data, rows, nd.tree_bytes(back))
                for a, b in zip(self.groups[key], after, strict=True):
                    check(a.row == b.row and a.status == b.status, f"回读时配合「{a.name}」发生偏差。")
                    if a.status != "verified":
                        check(
                            original[mo.MATES][a.start : a.end] == data[b.start : b.end], "只读配合发生变化。"
                        )
