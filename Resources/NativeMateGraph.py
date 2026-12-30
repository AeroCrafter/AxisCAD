"""Read all saved assembly mate sets and solve rigid translations in each local frame.

Only selected faces and axes with a verified operand can drive motion. An unparsed
constraint freezes the affected component, never a silently deleted equation.
"""

import collections
import itertools
import math
import re
import struct
from dataclasses import dataclass

import NativeDepth as nd
import SWMotion as mo
from NativeDepth import check, doubles
from NativeSolve import UNIT, ZERO, Solution, add, local_change, pose_key, translation
from sldprt.blocks import find_block, read_blocks
from SWMotion import dot, scale, vector

CLASSES = {
    "moMateCoincident": "coincident",
    "moMateConcentric": "concentric",
    "moMateDistanceDim_c": "distance",
    "moMateLimitDistanceDim_c": "distance",
    "moMateGearDim_c": "gear",
    "moMatePath_c": "path",
    "moMateWidth": "width",
    "moMateParallel": "parallel",
    "moMateSlot": "slot",
    "moMatePlanarAngleDim_c": "angle",
    "moMateLimitPlanarAngleDim_c": "angle",
}
LINEAR = {"coincident", "concentric", "distance", "width", "parallel"}
EPS = 1e-8


def header(m, r):
    name = r[1].encode("utf-16le")
    check(0 < len(name) <= 500)
    pattern = b"\xff\xfe\xff" + bytes([len(name) // 2]) + name
    offsets = [
        hit.start()
        for hit in re.finditer(re.escape(pattern), m)
        if m[hit.end() + 8 : hit.end() + 12] == struct.pack("<I", int(r[0]))
    ]
    check(len(offsets) == 1, "配合名与编号不唯一。")
    start = offsets[0]
    end = start + len(pattern)
    for _ in range(2):
        decl = m.rfind(b"\xff\xff\x01\x00", max(0, start - 90), start)
        if decl >= 0 and decl + 6 + int.from_bytes(m[decl + 4 : decl + 6], "little") == start:
            kind = m[decl + 6 : start].decode("ascii")
            start = decl
        else:
            check(start >= 2)
            start -= 2
            kind = int.from_bytes(m[start : start + 2], "little") & 32767
    return start, end, kind


def resolve_classes(m, rows):
    """Resolve class references by declaration order, never by the user's mate name."""
    marks = [header(m, r) for r in rows]
    first, count = struct.unpack_from("<IH", m)
    check(len(rows) == count and all(x[0] < y[0] for x, y in itertools.pairwise(marks)))
    declared = []
    uses = {}
    folders = set()
    for i, (_, _, token) in enumerate(marks):
        if isinstance(token, str):
            declared.append((i, token))
        elif token >= first:
            uses.setdefault(token, []).append(i)
        elif (
            rows[i][1].endswith("___EndTag___")
            and i
            and marks[i - 1][2] == token
            and rows[i][1] == rows[i - 1][1] + "___EndTag___"
            and len(rows[i - 1]) == len(rows[i]) == 5
        ):
            folders.update((i - 1, i))
    # A reference is valid only after declaration. The first class number
    # is saved in the stream header. Unused classes may be skipped.
    candidates = {}
    for token, ids in sorted(uses.items()):
        known = {rows[i][2] for i in ids if rows[i][2] != "unknown"}
        has_value = any(rows[i][3] for i in ids)
        candidates[token] = [
            j
            for j, (idx, kind) in enumerate(declared)
            if idx < ids[0]
            and (j == 0) == (token == first)
            and (not known or CLASSES.get(kind) in known)
            and (not has_value or kind.endswith("Dim_c") or kind == "moMatePath_c")
        ]
    for ordered in [list(candidates), list(reversed(candidates))]:
        forward = ordered == list(candidates)
        last = None
        for token in ordered:
            choices = [j for j in candidates[token] if last is None or (j > last if forward else j < last)]
            if not choices:
                candidates = {}
                break
            candidates[token] = choices
            last = min(choices) if forward else max(choices)
        if not candidates:
            break
    data = []
    for i, (row, (_, at, token)) in enumerate(zip(rows, marks, strict=True)):
        r = list(row)
        if i in folders:
            r[2] = "folder"
        if r[2] == "unknown":
            choices = candidates.get(token, [])
            if isinstance(token, str):
                r[2] = CLASSES.get(token, r[2])
            elif len(choices) == 1:
                r[2] = CLASSES.get(declared[choices[0]][1], r[2])
            elif choices and all(rows[i][3] == "" for i in uses[token]):
                non_dim = [j for j in choices if not declared[j][1].endswith("Dim_c")]
                if len(non_dim) == 1 and declared[non_dim[0]][1] == "moMateParallel":
                    r[2] = "parallel"
        stop = marks[i + 1][0] if i + 1 < len(marks) else len(m)
        data.append((r, at, stop))
    return data


@dataclass
class Joint:
    row: list
    start: int
    end: int
    paths: tuple
    points: list
    axes: list
    normals: list
    status: str
    detail: str = ""
    fixed: bool = False
    selection: tuple = ()
    gear: tuple | None = None

    @property
    def name(self):
        return self.row[1]

    @property
    def kind(self):
        return self.row[2]


def decode(m, r, a, b):
    paths = tuple(x.rstrip("/") for x in r[5:])
    joint = Joint(r, a, b, paths, [], [], [], "unsupported")
    if r[2] == "folder":
        joint.status = "folder"
        return joint
    if r[4] == "suppressed":
        joint.status = "suppressed"
        return joint
    from NativeGeometry import dimension, inline_size, path_distance

    if r[2] not in LINEAR | {"angle", "gear", "path"}:
        return joint
    size = 4 if r[2] == "width" else 2
    ops = {}
    for hit in re.finditer(re.escape(struct.pack("<I", int(r[0]))), m[a:b]):
        pos = hit.start() + a
        if pos + 112 > b:
            continue
        _, _, side, category, version = struct.unpack_from("<5I", m, pos)
        if version not in (9000, 11000, 13000, 14000) or side >= size or category > 6:
            continue
        if side in ops:
            return joint
        ops[side] = pos
    if len(ops) != size:
        return joint
    loc = [ops[i] for i in range(size)]
    if r[2] == "path":
        joint.fixed = True
        try:
            error = path_distance(m, *loc, b)
            if error < EPS:
                joint.status = "verified"
                joint.detail = "点在保存的路径上 · 保持路径参数"
        except (
            ValueError,
            IndexError,
            KeyError,
            RuntimeError,
            ImportError,
            ArithmeticError,
            struct.error,
            nd.zlib.error,
        ):
            pass
        return joint
    special = False
    for side, pos in enumerate(loc):
        extra = inline_size(m, pos, b)
        if extra:
            check(pos + extra + 116 <= b)
            v = doubles(m, pos + extra + 68, 6)
            joint.fixed = True
            joint.detail = "已核对内嵌几何轴线"
        else:
            v = doubles(m, pos + 64, 6)
            if r[2] == "coincident" and len(paths) == 1 and not abs(math.hypot(*v[3:]) - 1) < EPS:
                # A straight line mated to the assembly plane carries no UV extents.
                v = doubles(m, pos + 48, 6)
                special = True
        if not (all(math.isfinite(x) and abs(x) < 100 for x in v) and abs(math.hypot(*v[3:]) - 1) < EPS):
            return joint
        ops[side] = v
    if len(ops) != size:
        return joint
    joint.points = [ops[i][:3] for i in range(size)]
    joint.axes = [ops[i][3:] for i in range(size)]
    axis = joint.axes[0]
    if special:
        plane = joint.axes[1]
        if abs(dot(axis, plane)) < EPS and abs(dot(vector(*joint.points), plane)) < EPS:
            joint.fixed = True
            joint.status = "verified"
            joint.detail = "直线位于装配基准面"
        return joint
    if r[2] == "angle":
        value, limits = dimension(m[a:b], "D1")
        angle = math.acos(max(-1, min(1, dot(*joint.axes))))
        joint.fixed = True
        if abs(abs(value) - angle) < EPS and (not limits or limits[0] - EPS <= value <= limits[1] + EPS):
            joint.status = "verified"
            joint.detail = f"当前夹角 {math.degrees(value):.5g}° · 保持原方向"
        return joint
    if not all(abs(abs(dot(ax, axis)) - 1) < EPS for ax in joint.axes):
        return joint
    x, y = joint.points[:2]
    if size == 4:
        x = scale(add(x, y), 0.5)
        y = scale(add(*joint.points[2:]), 0.5)
    offset = vector(y, x)
    if r[2] == "gear":
        joint.fixed = True
        try:
            p, _ = dimension(m[a:b], "D1")
            q, _ = dimension(m[a:b], "D2")
        except (ValueError, struct.error):
            return joint
        separation = math.hypot(*vector(offset, scale(axis, dot(axis, offset))))
        if p > 0 and q > 0 and separation > EPS and abs(p - float(r[3])) < EPS:
            joint.detail = f"齿轮比 {p * 1000:.6g} ∶ {q * 1000:.6g} · 轴线平行，转角未求解"
            joint.status = "ratio"
            if all(i + 120 <= b for i in loc):
                joint.selection = (p, q, tuple(doubles(m, i + 112, 1)[0] for i in loc))
        return joint
    if r[2] == "concentric":
        joint.normals = [vector(e, scale(axis, dot(axis, e))) for e in UNIT]
    elif r[2] != "parallel":
        joint.normals = [axis]
    if r[2] == "distance":
        if not r[3] or not math.isfinite(float(r[3])):
            return joint
        error = abs(abs(dot(offset, axis)) - abs(float(r[3])))
        cylindrical = all(doubles(m, i + 48, 2) == (1.0, -1.0) for i in loc)
        if error >= EPS and cylindrical:
            value, limits = dimension(m[a:b], "D1")
            separation = math.hypot(*vector(offset, scale(axis, dot(axis, offset))))
            if abs(value - float(r[3])) <= EPS and (
                (limits and limits[0] - EPS <= separation <= limits[1] + EPS)
                or (not limits and abs(separation - value) < EPS)
            ):
                joint.detail = f"轴距 {separation * 1000:.6g} mm"
                if limits:
                    joint.detail += f" · 行程 {limits[0] * 1000:.6g} – {limits[1] * 1000:.6g} mm"
                joint.normals = []
                joint.fixed = True
                error = 0.0
    else:
        error = max((abs(dot(offset, e)) for e in joint.normals), default=0)
    joint.status = "verified" if error < EPS else "offset"
    return joint


def compressed(tree, path):
    models, root = tree
    for name in path.split("/"):
        matches = [
            r
            for r in models.get(root, [])
            if r.get("swName", "") + "-" + r.get("swReferenceNumber", "") == name
        ]
        if len(matches) != 1:
            return False
        ref = matches[0]
        if ref.get("swSuppressed") == "YES":
            return True
        root = ref.get("swModelRef")
    return False


def read_joints(m, rows, tree=None):
    try:
        model = None
        if tree is not None:
            xml = nd.ET.fromstring(tree)
            config = next(
                c
                for c in xml.findall("./{*}swConfigurationList/{*}swConfiguration")
                if c.get("swMostRecentConfiguration") == "YES"
            )
            model = (
                {
                    n.get("id"): n.findall("{*}swReference")
                    for n in xml.findall("./{*}swModelList/{*}swModel")
                },
                config.get("swModelRef"),
            )
        result = []
        for row, a, b in resolve_classes(m, rows):
            try:
                j = decode(m, row, a, b)
            except (ValueError, IndexError, KeyError, OverflowError, struct.error):
                j = Joint(row, a, b, tuple(x.rstrip("/") for x in row[5:]), [], [], [], "unsupported")
            if (
                model
                and j.status not in ("suppressed", "folder")
                and any(compressed(model, path) for path in j.paths)
            ):
                j.status = "inactive"
                j.detail = "参与件在当前配置已压缩"
            result.append(j)
        return result
    except (ValueError, IndexError, struct.error, OverflowError, UnicodeError, StopIteration):
        return [
            Joint(
                r,
                0,
                0,
                tuple(x.rstrip("/") for x in r[5:]),
                [],
                [],
                [],
                "suppressed" if r[4] == "suppressed" else "unsupported",
            )
            for r in rows
        ]


def sparse_solve(rows, rank):
    """Eliminate nearest moving members first. Leave unforced degrees of freedom at zero."""
    pivots = {}
    for lhs, rhs, name in rows:
        row = dict(lhs)
        while row:
            maximum = max(map(abs, row.values()))
            options = [v for v in row if abs(row[v]) >= maximum * 1e-4]
            used = [v for v in pivots if v in row]
            pivot = used[0] if used else min(options, key=lambda v: (rank[v[0]], -abs(row[v]), v))
            weight = row.pop(pivot)
            if pivot not in pivots:
                pivots[pivot] = ({j: x / weight for j, x in row.items()}, rhs / weight)
                break
            terms, scalar = pivots[pivot]
            rhs -= weight * scalar
            for j, x in terms.items():
                value = row.get(j, 0.0) - weight * x
                if abs(value) < 1e-10:
                    row.pop(j, None)
                else:
                    row[j] = value
        else:
            check(abs(rhs) < EPS, f"配合「{name}」与新尺寸冲突，未写出。")
    solved = {}
    # Rows are not necessarily inserted in pivot order.
    pending = set(pivots)
    while pending:
        ready = [i for i in pending if not pending.intersection(pivots[i][0])]
        check(ready, "约束矩阵不稳定。")
        for v in ready:
            row, b = pivots[v]
            solved[v] = b - sum(w * solved.get(j, 0.0) for j, w in row.items())
            pending.remove(v)
    for row, rhs, name in rows:
        check(abs(sum(w * solved.get(j, 0.0) for j, w in row.items()) - rhs) < EPS, f"配合「{name}」未收敛。")
    result = {k: tuple(solved.get((k, i), 0.0) for i in range(3)) for k in rank}
    check(all(math.hypot(*v) < 0.1 for v in result.values()), "联动位移超限。")
    return {k: tuple(0.0 if abs(x) < 1e-11 else x for x in v) for k, v in result.items()}


def graph_rows(joints, refs, drivers, old, new, transmitted):
    """Bind each endpoint to the original component path and current pose."""
    locked = set()
    graph = collections.defaultdict(set)
    rows = []
    moved_centres = {}
    for joint in joints:
        names = tuple(x.split("/")[0] for x in joint.paths)
        if joint.status in ("suppressed", "folder", "inactive"):
            continue
        if joint.status != "verified" or joint.fixed or len(names) != 2 or names[0] == names[1]:
            locked.update(names)
            check(not set(names).intersection(drivers), f"「{joint.name}」未能核对原配合的两端。")
            continue
        for name, path in zip(names, joint.paths):
            if path != name or joint.kind in ("parallel", "width"):
                locked.add(name)
        graph[names[0]].add(names[1])
        graph[names[1]].add(names[0])
        shifts = [transmitted.get(path, ZERO) for path in joint.paths]
        for side, name in enumerate(names):
            if name not in drivers:
                continue
            check(
                joint.kind in ("concentric", "coincident", "distance"), f"无法定位「{joint.name}」的驱动面。"
            )
            pose = mo.transform(refs[name])
            delta = local_change(old, new, pose, joint.points[side], joint.axes[side], joint.kind)
            shifts[side] = delta
            moved_centres[name, joint.name] = delta
        for normal in joint.normals:
            rows.append((names, normal, dot(normal, vector(shifts[1], shifts[0])), joint.name))
    return graph, locked, rows, moved_centres


def position_offsets(data, pose, kind):
    """The identity orientation may be elided. Match its four stored doubles and field tag."""
    full = [i + 72 for i in mo.occurrences(data, pose)]
    if full or not mo.close(pose[:9], (1, 0, 0, 0, 1, 0, 0, 0, 1)):
        return full
    axis = max(range(9, 12), key=lambda i: abs(pose[i]))
    token = struct.pack("<d", pose[axis])[-5:]
    hits = []
    for hit in re.finditer(re.escape(token), data):
        pos = hit.start() - 3 - 8 * (axis - 9)
        if pos < 4 or pos + 36 > len(data) or not mo.close(doubles(data, pos, 4), pose[9:]):
            continue
        tag = bytes(data[pos - 4 : pos])
        if kind == mo.MATES and tag not in (bytes(4), b"\0\1\0\0"):
            continue
        if kind == nd.CONFIG and tag != b"\0\0\1\0":
            continue
        if kind == nd.DISPLAY and data[pos + 32 : pos + 36] != bytes(4):
            continue
        hits.append(pos)
    return hits


def operand(m, joint, pose, side):
    offsets = [joint.start + x for x in position_offsets(m[joint.start : joint.end], pose, mo.MATES)]
    check(
        len(offsets) == 3 and offsets[2] - offsets[1] in (36, 108),
        f"无法定位「{joint.name}」的三个变换记录。",
    )
    first, second, current = offsets
    header = current + 41
    check(
        header + 112 <= joint.end
        and struct.unpack_from("<I", m, header)[0] == int(joint.row[0])
        and struct.unpack_from("<I", m, header + 8)[0] == side,
        "配合变换与选中面不一致。",
    )
    point, axis = joint.points[side], joint.axes[side]
    anchor = header + 64
    check(mo.close(doubles(m, anchor, 6), point + axis))
    samples = []
    for i in range(first + 32, min(second - 47, first + 696)):
        v = doubles(m, i, 6)
        # Selection points are sometimes saved with single-precision
        # coordinates. The solved operand and axis remain double precision.
        if math.dist(v[:3], point) < 1e-7 and math.dist(v[3:], axis) < 1e-7:
            samples.append(i)
    check(1 <= len(samples) <= 2, f"「{joint.name}」的选面记录无法对应。")
    return offsets, [anchor, *samples]


def movement(m, refs, name, joints, delta, shift):
    pose = mo.transform(refs[name])
    labels = []
    positions = []
    witnesses = []
    for j in joints:
        if name not in j.paths or j.status in ("suppressed", "folder", "inactive"):
            continue
        check(j.status == "verified" and len(j.paths) == 2, "配合端点不唯一。")
        labels.append(j.name)
        local = delta.get((name, j.name), ZERO)
        if shift == ZERO and local == ZERO:
            continue
        loc, pts = operand(m, j, pose, j.paths.index(name))
        if shift != ZERO:
            positions.extend(loc)
        witnesses.extend((i, local) for i in pts)
    if shift != ZERO:
        # Disabled records preserve their stored poses. They are byte-checked on reopen.
        disabled = [
            (j.start, j.end) for j in joints if name in j.paths and j.status in ("suppressed", "inactive")
        ]
        active = [i for i in position_offsets(m, pose, mo.MATES) if not any(a <= i < b for a, b in disabled)]
        check(
            positions and sorted(positions) == active,
            f"「{name}」另有未确认的配合位置。",
        )
    return Solution(pose, shift, labels, positions, witnesses)


def network(m, refs, joints, drivers, old, new, transmitted=None):
    transmitted = transmitted or {}
    graph, locked, rows, delta = graph_rows(joints, refs, drivers, old, new, transmitted)
    # Prefer moving just the changed part when that satisfies every equation.
    # Increase the radius only when its neighbours have to follow.
    check(not drivers.intersection(locked), "选中零件存在不能安全重建的配合。")
    levels = {k: 0 for k in sorted(drivers)}
    for names, _, rhs, label in rows:
        if transmitted and abs(rhs) > 1e-12:
            for name in names:
                if name in refs and name not in locked:
                    levels[name] = 0
    candidates = collections.deque(sorted(levels))
    while candidates:
        name = candidates.popleft()
        for other in sorted(graph[name]):
            if other not in levels and other in refs and other not in locked:
                levels[other] = levels[name] + 1
                candidates.append(other)
    last = None
    for radius in sorted(set(levels.values())) or [0]:
        rank = {k: q for k, q in levels.items() if q <= radius and k not in locked}
        equations = []
        for names, normal, rhs, label in rows:
            lhs = {
                (name, i): sign * x
                for name, sign in zip(names, (1, -1))
                if name in rank
                for i, x in enumerate(normal)
                if abs(x) > 1e-10
            }
            if lhs or abs(rhs) > 1e-12:
                equations.append((lhs, rhs, label))
        try:
            if not transmitted and radius == 0 and not any(set(names) <= drivers for names, _, _, _ in rows):
                motions = {
                    k: translation(
                        [
                            (n if names[0] == k else scale(n, -1), r, label)
                            for names, n, r, label in rows
                            if k in names
                        ]
                    )
                    for k in sorted(drivers)
                }
            else:
                motions = sparse_solve(equations, rank)
        except ValueError as exc:
            if last is None:
                last = exc
            continue
        return {
            k: movement(m, refs, k, joints, delta, shift)
            for k, shift in motions.items()
            if k in drivers or shift != ZERO
        }
    raise last or ValueError("无法求解关联配合。")


def digest_report(groups):
    totals = collections.Counter(j.status for joints in groups.values() for j in joints)
    return {
        "verified": totals["verified"],
        "suppressed": totals["suppressed"],
        "inactive": totals["inactive"],
        "ratio": totals["ratio"],
        "offset": totals["offset"],
        "unsupported": totals["unsupported"],
        "folders": totals["folder"],
        "documents": len(groups),
    }


def read_set(paths):
    from NativeParameters import table

    groups = {}
    for p in paths:
        if p.suffix.casefold() != ".sldasm":
            continue
        blocks = read_blocks(p.read_bytes())
        block = find_block(blocks, mo.MATES)
        if not block:
            continue
        m = nd.unpack(block, 64 * 1024**2)
        if len(m) == 6 and m[4:] == bytes(2):
            groups[p.name] = []
            continue
        rows = table(p, True)
        check(rows, "存在不能解析的装配配合。")
        groups[p.name] = read_joints(m, rows, nd.tree_bytes(blocks))
    from NativeGears import bind

    mapped = {p.name.casefold(): p for p in paths}
    for name, joints in groups.items():
        bind(name.casefold(), mapped, joints)
    return groups


def overview(source, raw, info):
    from NativeParameters import TOOLS

    if not (TOOLS / "mates").is_file():
        return
    try:
        groups = read_set(nd.project_files(source, raw))
        info["mateInfo"] = digest_report(groups)
        rows = []
        details = []
        gears = {}
        for name, joints in groups.items():
            for joint in joints:
                if joint.status == "folder":
                    continue
                rows.append([name, joint.name, joint.kind, joint.status, *joint.paths])
                details.append(joint.detail)
                if joint.gear:
                    gears[str(len(rows) - 1)] = joint.gear
        info["mateDetails"] = details
        info["gearPairs"] = gears
        info["mateRows"] = rows
        from NativeDrive import annotate

        annotate(source, groups, info)
    except (
        ValueError,
        RuntimeError,
        OSError,
        struct.error,
        IndexError,
        KeyError,
        nd.subprocess.SubprocessError,
        nd.ET.ParseError,
    ):
        info["warnings"].append("部分子装配未能读取，未汇总配合。")


def nested_operand(data, joint, side, pose, parent):
    """Nested operands save two global transforms followed by the subassembly frame."""
    check(
        joint.status == "verified"
        and len(joint.paths) == 2
        and joint.kind in ("coincident", "concentric", "distance"),
        f"无法重建上层配合「{joint.name}」。",
    )
    m = data[joint.start : joint.end]
    hits = position_offsets(m, pose, mo.MATES)
    check(len(hits) == 2, "上层装配的定位记录不唯一。")
    selection, last = hits
    header = last + 108 + 41
    check(
        header + 112 <= len(m)
        and last + 108 in position_offsets(m, parent, mo.MATES)
        and struct.unpack_from("<I", m, header)[0] == int(joint.row[0])
        and struct.unpack_from("<I", m, header + 8)[0] == side,
        "上层装配的配合实例不一致。",
    )
    point = joint.points[side] + joint.axes[side]
    check(mo.close(doubles(m, header + 64, 6), point))
    points = [
        k for k in range(selection + 32, min(selection + 696, last - 47)) if mo.close(doubles(m, k, 6), point)
    ]
    check(1 <= len(points) <= 2, "上层配合的定位点不唯一。")
    return [joint.start + k for k in (selection, last, header + 64, *points)]


def inherited(tree, data, joints, solutions, part):
    """Trace an operand path through the actual parent models, including repeated children."""
    from NativeSolve import rotate
    from sldprt.assembly import IDENTITY, compose, rigid_transform

    models = {i.get("id"): i for i in tree.findall("./{*}swModelList/{*}swModel")}
    files = nd.tree_files(tree)
    root = tree.find("./{*}swConfigurationList/{*}swConfiguration").get("swModelRef")
    deltas = {}
    changes = {}
    for joint in joints:
        if joint.status in ("folder", "suppressed", "inactive"):
            continue
        for side, path in enumerate(joint.paths):
            chain = path.split("/")
            if len(chain) < 2:
                continue
            mid = root
            mat = IDENTITY
            for step, label in enumerate(chain):
                model = models.get(mid)
                if model is None:
                    break
                matches = [
                    x
                    for x in model.findall("{*}swReference")
                    if x.get("swSuppressed") == "NO"
                    and x.get("swName") + "-" + x.get("swReferenceNumber") == label
                ]
                if len(matches) != 1:
                    break
                ref = matches[0]
                parent = mat
                mat = compose(rigid_transform(ref.get("swTransform"))[0], parent)
                key = pose_key(files[model.get("swFileRef")], ref)
                mid = ref.get("swModelRef")
                if step + 1 != len(chain) or key not in solutions:
                    continue
                child = solutions[key]
                check(
                    files[models[mid].get("swFileRef")] != part,
                    f"配合「{joint.name}」直接引用了改形的下层实体。",
                )
                if child.shift == ZERO:
                    continue
                check(len(chain) == 2 and mo.close(child.pose, mo.transform(ref)), "下层实例坐标不唯一。")
                global_pose = tuple(mat[:3] + mat[4:7] + mat[8:11] + mat[12:16])
                parent_pose = tuple(parent[:3] + parent[4:7] + parent[8:11] + parent[12:16])
                delta = rotate(parent_pose, child.shift)
                deltas[path] = delta
                for at in nested_operand(data, joint, side, global_pose, parent_pose):
                    check(at not in changes)
                    changes[at] = delta
    return deltas, changes
