"""Fixed-axis gear trains in an existing, resolved native assembly.

Represent each rigid motion as an angular gain about a line in the owning
assembly. The geometry of the original joints establishes which parts are
keyed together. Saved positions are the phase origin, even for repeated drives.
"""

import ctypes
import json
import math
import os
import re
import struct
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from xml.etree import ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))
import NativeDepth as nd
import NativeGears as gears
import NativeMateGraph as graph
import SWMotion as mo
from NativeDepth import check, doubles, put
from NativeRecognition import cross, unit
from NativeSolve import add, rotate
from SWMotion import dot, scale, vector
from sldprt.assembly import IDENTITY, compose, rigid_transform
from sldprt.blocks import find_block, read_blocks

EPS = 1e-8
DISABLED = {"folder", "inactive", "suppressed"}


def rot(axis, angle, v):
    return add(
        add(scale(v, math.cos(angle)), scale(cross(axis, v), math.sin(angle))),
        scale(axis, dot(v, axis) * (1 - math.cos(angle))),
    )


def radial(point, axis):
    return vector(point, scale(axis, dot(point, axis)))


@dataclass(frozen=True)
class Spin:
    axis: tuple
    pivot: tuple
    gain: float

    def point(self, p, radians):
        return add(self.pivot, self.direction(vector(p, self.pivot), radians))

    def direction(self, v, radians):
        return rot(self.axis, self.gain * radians, v)

    def pose(self, before, radians):
        axes = sum((tuple(self.direction(before[i : i + 3], radians)) for i in (0, 3, 6)), ())
        return axes + tuple(self.point(before[9:12], radians)) + (before[12],)

    def same(self, other):
        return (
            math.dist(self.pivot, other.pivot) < EPS
            and abs(self.gain - other.gain) < EPS
            and math.dist(self.axis, other.axis) < EPS
        )

    def world(self, parent):
        return Spin(rotate(parent, self.axis), add(rotate(parent, self.pivot), parent[9:12]), self.gain)


def compact(matrix):
    return tuple(matrix[:3] + matrix[4:7] + matrix[8:11] + matrix[12:16])


def matrix(pose):
    return [*pose[:3], 0.0, *pose[3:6], 0.0, *pose[6:9], 0.0, *pose[9:13]]


def name(ref):
    return ref.get("swName") + "-" + ref.get("swReferenceNumber")


def configuration(tree):
    root = ET.fromstring(tree)
    files = nd.tree_files(root)
    cfg = root.findall("./{*}swConfigurationList/{*}swConfiguration")
    check(len(cfg) == 1 and cfg[0].get("swID") == "0", "传动仅支持一个已解析的配置。")
    models = {m.get("id"): m for m in root.findall("./{*}swModelList/{*}swModel")}
    return root, files, models, cfg[0].get("swModelRef")


def drive_paths(tree, owner, refs, spins):
    """Expand every occurrence of this subassembly into document coordinates."""
    root, files, models, mid = configuration(tree)
    count = 0

    def walk(index, prefix, parent, seen):
        nonlocal count
        check(len(seen) < 25 and index not in seen and index in models)
        model = models[index]
        host = files.get(model.get("swFileRef"))
        for ref in model.findall("{*}swReference"):
            if ref.get("swSuppressed") == "YES":
                continue
            count += 1
            check(count <= 30000)
            part = name(ref)
            key = prefix + part
            next_id = ref.get("swModelRef")
            if host == owner.casefold() and part in spins:
                check(
                    ref.get("swID") == refs[part].get("swID")
                    and ref.get("swFlexible") == "NO"
                    and mo.close(mo.transform(ref), mo.transform(refs[part])),
                    f"「{key}」与原子装配的初始位置不一致。",
                )
                check(not models[next_id].findall("{*}swReference"), "传动中有独立的子装配。")
                world = compact(compose(matrix(mo.transform(ref)), parent))
                yield key, part, ref, world, spins[part].world(compact(parent))
            elif next_id in models and models[next_id].findall("{*}swReference"):
                mat, _ = rigid_transform(ref.get("swTransform"))
                yield from walk(next_id, key + "/", compose(mat, parent), seen | {index})

    return walk(mid, "", IDENTITY, set())


def rigid_neighbour(joint, side, motion):
    """A coaxial bearing allows relative spin. An off-axis pin carries its holder."""
    if joint.kind not in {"coincident", "parallel", "concentric", "distance"} or not joint.axes:
        raise ValueError(f"无法确定「{joint.name}」的旋转自由度。")
    if abs(dot(motion.axis, joint.axes[side])) < 1 - EPS:
        return True
    if joint.kind == "concentric":
        return math.dist(motion.pivot, radial(joint.points[side], motion.axis)) > EPS
    return False


def pattern(refs, motions, axle):
    """Accept an un-mated set only if all local frames form one complete circular array."""
    paired = set()
    for member, mv in list(motions.items()):
        if member in paired:
            continue
        cohort = [k for k, r in refs.items() if r.get("swModelRef") == refs[member].get("swModelRef")]
        if len(cohort) < 2 or all(k in motions for k in cohort):
            continue
        check(3 <= len(cohort) <= 128 and len(set(cohort) & motions.keys()) == 1, "无法确认圆周阵列的种子。")
        pose = mo.transform(refs[member])
        check(math.dist(radial(pose[9:12], mv.axis), axle) > EPS)
        orbit = Spin(mv.axis, axle, 1.0)
        remaining = set(cohort) - {member}
        for i in range(1, len(cohort)):
            angle = math.tau * i / len(cohort)
            expected = orbit.pose(pose, angle)
            found = [k for k in remaining if mo.close(mo.transform(refs[k]), expected)]
            check(len(found) == 1, "重复零件的原始阵列位置不唯一。")
            k = found[0]
            remaining.remove(k)
            pivot = orbit.point(mv.pivot, angle)
            motions[k] = Spin(mv.axis, pivot, mv.gain)
            paired.add(k)
    return paired


def mechanism(refs, joints, driver):
    ratios = [j for j in joints if j.status == "ratio" and j.gear]
    check(ratios and any(driver in j.paths for j in ratios), "找不到传动输入件。")
    raw_axis = tuple(unit(ratios[0].axes[0]))
    axis = (
        raw_axis
        if raw_axis[max(range(3), key=lambda i: abs(raw_axis[i]))] > 0
        else tuple(scale(raw_axis, -1))
    )
    pivots = {}
    for j in ratios:
        for k, point, normal in zip(j.paths, j.points, j.axes, strict=True):
            check(k in refs and abs(abs(dot(normal, axis)) - 1) < EPS)
            pivot = radial(point, axis)
            if k in pivots:
                check(math.dist(pivots[k], pivot) < EPS)
            pivots[k] = pivot
    motion = {driver: Spin(axis, pivots[driver], 1.0)}
    used = set()
    while True:
        size = len(motion)
        for j in joints:
            if j.status in DISABLED:
                continue
            for idx, key in enumerate(j.paths):
                if key not in motion:
                    continue
                value = motion[key]
                check(
                    len(j.paths) == 2 and j.status in {"ratio", "verified"},
                    f"「{j.name}」还有未确认的传动约束。",
                )
                other = j.paths[1 - idx]
                target = None
                if j.status == "ratio":
                    check(j.gear and math.dist(value.pivot, pivots[key]) < EPS)
                    first, second, sign = j.gear
                    gain = value.gain * sign * (first / second if idx == 0 else second / first)
                    target = Spin(axis, pivots[other], gain)
                    used.add(j.name)
                elif rigid_neighbour(j, idx, value):
                    target = value
                if target is not None:
                    check(other in refs, f"「{j.name}」的另一端不在可旋转组件中。")
                    if other in motion:
                        check(motion[other].same(target), f"「{j.name}」的传动闭环冲突。")
                    else:
                        motion[other] = target
        if len(motion) == size:
            break
    check(len(used) == len(ratios), "存在不相连的齿轮系，无法统一求解。")
    # The shaft shared by the sun and internal ring is also the pattern axis.
    candidates = [
        p
        for key, p in pivots.items()
        if any(
            name != key and math.dist(other, p) < EPS and abs(motion[name].gain - motion[key].gain) > EPS
            for name, other in pivots.items()
        )
    ]
    extra = set()
    if candidates:
        check(all(math.dist(p, candidates[0]) < EPS for p in candidates))
        extra = pattern(refs, motion, candidates[0])
    for j in joints:
        if j.status in DISABLED:
            continue
        check(not extra.intersection(j.paths), "阵列成员另有配合，停止传动。")
    return motion


def dimensions(source, owner, joints, driver):
    refs = mo.references(nd.tree_bytes(read_blocks(owner.read_bytes())))
    spins = mechanism(refs, joints, driver)
    tree = nd.tree_bytes(read_blocks(source.read_bytes()))
    occurrences = list(drive_paths(tree, owner.name, refs, spins))
    check(
        occurrences
        and len({path for path, _, _, _, _ in occurrences}) == len(occurrences)
        and {k for _, k, _, _, _ in occurrences} == spins.keys(),
        "无法找到传动的所有实例。",
    )
    return refs, spins, occurrences


def annotate(source, groups, info):
    drives = []
    indices = {x["label"]: i for i, x in enumerate(info["items"]) if x.get("placement")}
    for owner, joints in groups.items():
        ratios = [j for j in joints if j.status == "ratio" and j.gear]
        if not ratios:
            continue
        try:
            first = next((j for j in ratios if j.gear[2] == -1), ratios[0])
            driver = first.paths[0]
            member = source.with_name(owner)
            refs, spins, occurrences = dimensions(source, member, joints, driver)
            items = []
            for path, k, ref, pose, motion in occurrences:
                index = indices[path]
                check(mo.close(compact(info["items"][index]["placement"]), pose))
                items.append(
                    dict(
                        index=index,
                        axis=motion.axis,
                        pivot=scale(motion.pivot, 1000),
                        gain=motion.gain,
                        wheel=any(
                            refs[k].get("swModelRef") == refs[t].get("swModelRef")
                            for j in ratios
                            for t in j.paths
                        ),
                    )
                )
            names = {key: spins[key].gain for j in ratios for key in j.paths}
            drives.append(
                dict(
                    owner=owner,
                    driver=driver,
                    gears=names,
                    members=items,
                    ownerSHA=nd.digest(member.read_bytes()),
                )
            )
        except (
            KeyError,
            IndexError,
            ValueError,
            RuntimeError,
            ArithmeticError,
            TypeError,
            OSError,
            struct.error,
            ET.ParseError,
        ):
            continue
    if drives:
        info["drives"] = drives


def relocate_xml(tree, root, placements):
    def replacement(match):
        node = match.group()
        token = re.search(rb'\bid="([0-9]+)"', node)
        if not token or token[1].decode() not in placements:
            return node
        value = placements[token[1].decode()]
        return re.sub(rb'swTransform="[^"]*"', b'swTransform="' + value.encode() + b'"', node)

    for node in root.findall("./{*}swModelList/{*}swModel/{*}swReference"):
        if node.get("id") in placements:
            node.set("swTransform", placements[node.get("id")])
    result = re.sub(rb"<swReference\s[^>]*>", replacement, tree)
    check(ET.tostring(root) == ET.tostring(ET.fromstring(result)), "实例树发生额外变化。")
    return result


def turn_records(raw, refs, spins, joints, angle):
    blocks = read_blocks(raw)
    config = nd.unpack(find_block(blocks, nd.CONFIG), 64 * 1024**2)
    m = nd.unpack(find_block(blocks, mo.MATES), 64 * 1024**2)
    c1 = bytearray(config)
    m1 = bytearray(m)
    used = set()
    for k, spin in spins.items():
        pose = mo.transform(refs[k])
        new = spin.pose(pose, angle)
        hits = mo.occurrences(config, pose)
        check(len(hits) == 1, f"「{k}」配置中的定位不唯一。")
        put(c1, hits[0], *new)
        matched = []
        for j in joints:
            if k not in j.paths or j.status in DISABLED:
                continue
            check(not j.fixed or j.status == "ratio")
            side = j.paths.index(k)
            offsets, points = graph.operand(m, j, pose, side)
            check(len(points) == 3 and offsets[2] - offsets[1] == 108)
            for at in offsets:
                check(at not in used)
                used.add(at)
                check(mo.close(doubles(m, at - 72, 13), pose))
                put(m1, at - 72, *new)
                matched.append(at - 72)
            for pos in points:
                check(pos not in used)
                used.add(pos)
                v = doubles(m, pos, 6)
                put(m1, pos, *spin.point(v[:3], angle), *spin.direction(v[3:], angle))
        check(sorted(matched) == mo.occurrences(m, pose), f"「{k}」存在未关联的传动位置。")
    return {nd.CONFIG: c1, mo.MATES: m1}


def frame_index(data):
    """Look up rigid placements by translation and compare all 13 doubles.
    Occurrences share scale 1. Index them once in very large display streams.
    """
    index = {}
    marker = struct.pack("<d", 1.0)
    pos = 96
    while (pos := data.find(marker, pos)) >= 0:
        start = pos - 96
        x, y, z = struct.unpack_from("<3d", data, pos - 24)
        if max(abs(x), abs(y), abs(z)) < 1e4 and all(math.isfinite(v) for v in (x, y, z)):
            index.setdefault(round(x * 1.0e6), []).append(start)
        pos += 1

    def offsets(pose):
        check(pose[12] == 1 and len(pose) == 13)
        key = round(pose[9] * 1.0e6)
        return [
            i
            for group in (key - 1, key, key + 1)
            for i in index.get(group, ())
            if mo.close(doubles(data, i, 13), pose)
        ]

    return offsets


def move_file(path, owner, refs, spins, joints, radians):
    raw = path.read_bytes()
    blocks = read_blocks(raw)
    tree = nd.tree_bytes(blocks)
    root, files, _, _ = configuration(tree)
    if owner.name.casefold() not in files.values():
        return None
    moves = list(drive_paths(tree, owner.name, refs, spins))
    if not moves:
        return None
    check(len(moves) % len(spins) == 0 and len({key for key, *_ in moves}) == len(moves))
    if path != owner:
        for j in joints:
            if j.status in DISABLED:
                continue
            for other in j.paths:
                check(other.split("/")[-1] not in spins, f"上层配合「{j.name}」限制了齿轮转动。")
    data = nd.unpack(find_block(blocks, nd.DISPLAY), 256 * 1024**2)
    display = bytearray(data)
    lookup = frame_index(data)
    positions = {}
    used = set()
    for key, k, ref, pose, world in moves:
        expected = world.pose(pose, radians)
        loc = lookup(pose)
        check(len(loc) == 1 and loc[0] not in used, f"「{key}」没有唯一显示位置。")
        used.add(loc[0])
        put(display, loc[0], *expected)
        matrix1 = matrix(spins[k].pose(mo.transform(ref), radians))
        target = ref.get("id")
        check(target and target.isdigit())
        transform = " ".join(format(v, ".17g") for v in matrix1)
        check(positions.setdefault(target, transform) == transform)
    rotated = relocate_xml(tree, root, positions)
    edits = {nd.TREE: rotated, nd.DISPLAY: display}
    if path == owner:
        edits.update(turn_records(raw, refs, spins, joints, radians))
    result = nd.rewrite(raw, edits)
    return result, moves


def verify_owner(src, after, spins, joints, radians):
    from NativeParameters import table

    before = mo.references(nd.tree_bytes(read_blocks(src.read_bytes())))
    data = after.read_bytes()
    blocks = read_blocks(data)
    tree = nd.tree_bytes(blocks)
    actual = mo.references(tree)
    check(before.keys() == actual.keys())
    config = nd.unpack(find_block(blocks, nd.CONFIG), 64 * 1024**2)
    mates = nd.unpack(find_block(blocks, mo.MATES), 64 * 1024**2)
    for key, ref in before.items():
        pose = mo.transform(ref)
        check(mo.close(mo.transform(actual[key]), spins[key].pose(pose, radians) if key in spins else pose))
        if key in spins:
            check(len(mo.occurrences(config, mo.transform(actual[key]))) == 1)
    rows = table(after, True)
    check(rows == table(src, True), "原生配合记录的名称或引用发生变化。")
    back = graph.read_joints(mates, rows, tree)
    checked = []
    for j, t in zip(joints, back, strict=True):
        check(t.row == j.row and t.status == j.status, f"回读「{j.name}」未通过。")
        if not set(j.paths).intersection(spins) or j.status in DISABLED:
            continue
        checked.append(j.name)
        for side, k in enumerate(j.paths):
            if k in spins:
                graph.operand(mates, t, mo.transform(actual[k]), side)
                check(mo.close(t.points[side], spins[k].point(j.points[side], radians)))
                check(mo.close(t.axes[side], spins[k].direction(j.axes[side], radians)))
        if j.status == "ratio":
            first, second = j.paths
            axis = spins[first].axis

            # Recover whole turns relative to the requested change. The exact
            # matrix cannot by itself distinguish 360° from 0°.
            def increment(key):
                measured = gears.angle(mo.transform(before[key]), mo.transform(actual[key]), axis)
                return measured + math.tau * round((spins[key].gain * radians - measured) / math.tau)

            check(
                abs(gears.rotation(j.gear, increment(first)) - increment(second)) < EPS,
                f"「{j.name}」的输出转角不符合原齿数。",
            )
    return checked


def verify_file(target, owner, refs, spins, moves, radians):
    blocks = read_blocks(target.read_bytes())
    tree = nd.tree_bytes(blocks)
    placements = list(drive_paths(tree, owner.name, refs, spins))
    check(len(placements) == len(moves))
    display = nd.unpack(find_block(blocks, nd.DISPLAY), 256 * 1024**2)
    lookup = frame_index(display)
    for before, after in zip(moves, placements, strict=True):
        key, _, _, expected, world = before
        check(
            key == after[0] and mo.close(world.pose(expected, radians), after[3]),
            f"「{key}」传动后定位不符。",
        )
        check(len(lookup(after[3])) == 1, f"「{key}」传动后显示与装配树不一致。")


def save(source, target, job):
    source = source.absolute()
    target = target.absolute()
    check(source.is_file() and not source.is_symlink() and source.suffix.casefold() == ".sldasm")
    check(target.parent.is_dir() and not os.path.lexists(target), "请选择未被使用的文件夹。")
    degrees = job["degrees"]
    check(
        type(degrees) in (int, float) and math.isfinite(degrees) and 1e-6 <= abs(degrees) <= 3600,
        "请输入非零的传动角度，范围为正负十圈。",
    )
    radians = math.radians(degrees)
    data = source.read_bytes()
    check(nd.digest(data) == job["sourceSHA"], "原装配有变化，请重开。")
    files = nd.project_files(source, data)
    hosts = {p.name: p for p in files if p.suffix.casefold() == ".sldasm"}
    owner = hosts.get(job["owner"])
    check(owner and nd.digest(owner.read_bytes()) == job["ownerSHA"], "原齿轮箱文件已改变。")
    signatures = {p: nd.digest(p.read_bytes()) for p in files}
    groups = graph.read_set(files)
    joints = groups[owner.name]
    refs, spins, occurrences = dimensions(source, owner, joints, job["driver"])
    changed = {}
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        folder = Path(tmp) / "result"
        folder.mkdir()
        for path in files:
            out = folder / path.name
            result = None
            if path.name in hosts:
                result = move_file(path, owner, refs, spins, groups.get(path.name, []), radians)
            if result is not None:
                payload, moved = result
                changed[path.name] = moved
            else:
                payload = path.read_bytes()
            out.write_bytes(payload)
            check(out.read_bytes() == payload)
        check(owner.name in changed and source.name in changed)
        newrefs = mo.references(nd.tree_bytes(read_blocks((folder / owner.name).read_bytes())))
        verified = verify_owner(owner, folder / owner.name, spins, joints, radians)
        for filename, moves in changed.items():
            verify_file(folder / filename, owner, newrefs, spins, moves, radians)
        check(all(nd.digest(p.read_bytes()) == signatures[p] for p in files), "传动过程中原件发生变化。")
        check(
            nd.digest(source.read_bytes()) == job["sourceSHA"]
            and nd.digest(owner.read_bytes()) == job["ownerSHA"]
        )
        destination = ctypes.CDLL(None, use_errno=True).renamex_np
        if destination(os.fsencode(folder), os.fsencode(target), 4) != 0:
            raise OSError(ctypes.get_errno(), "不能创建装配副本。")
    return dict(
        instances=len(occurrences),
        constraints=len(verified),
        updated=list(changed),
        turns={k: v.gain * degrees for k, v in spins.items()},
        files=len(files),
    )


def with_part(source, target, job):
    """Stage a rebuild and a gear drive as one atomic, verified project edit."""
    original = source.read_bytes()
    check(source.suffix.casefold() == ".sldasm" and nd.digest(original) == job["sourceSHA"])
    paths = nd.project_files(source, original)
    digests = {p: nd.digest(p.read_bytes()) for p in paths}
    members = {p.name: p for p in paths}
    request = dict(job["drive"])
    owner = members.get(request["owner"])
    check(owner in digests and digests[owner] == request.get("ownerSHA"), "齿轮箱已经改变，请重新打开。")
    check(not os.path.lexists(target), "目标已存在。")
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        stage = Path(tmp) / "edit"
        output = Path(tmp) / "drive"
        edit = {k: v for k, v in job.items() if k != "drive"}
        report = nd.save(source, stage, edit)
        request.update(
            sourceSHA=nd.digest((stage / source.name).read_bytes()),
            ownerSHA=nd.digest((stage / owner.name).read_bytes()),
        )
        turned = save(stage / source.name, output, request)
        check(
            turned["files"] == len(paths)
            and all(p.is_file() and nd.digest(p.read_bytes()) == d for p, d in digests.items()),
            "保存过程中源文件发生变化。",
        )
        report["drive"] = turned
        report["updated"] = sorted(set(report["updated"] + turned["updated"]))
        if "component" in job and "part" not in job:
            import NativeInline

            saved = NativeInline.original((output / source.name).read_bytes(), job["component"])
        else:
            saved = (output / Path(job["part"]).name).read_bytes()
        check(nd.digest(saved) == report["sha"])
        if ctypes.CDLL(None, use_errno=True).renamex_np(os.fsencode(output), os.fsencode(target), 4) != 0:
            raise OSError(ctypes.get_errno(), "不能创建装配副本。")
        return report


if __name__ == "__main__":
    try:
        print(
            json.dumps(save(Path(sys.argv[2]), Path(sys.argv[3]), json.load(sys.stdin)), ensure_ascii=False)
        )
    except Exception as exc:
        sys.exit(str(exc)[:220] or "无法完整验证齿轮传动，已停止保存。")
