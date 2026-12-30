"""Check fixed-centre gear pairs against the selected circular tooth surfaces.

The saved phase is the origin. Only the incremental fixed-axis relation can be
derived from the two tooth counts. A carrier or a change of axes is unsupported.
"""

import math
from xml.etree import ElementTree as ET

import NativeDepth as nd
import NativeGeometry as geo
import SWMotion as motion
from NativeDepth import check
from NativeRecognition import LOCAL
from sldprt.blocks import find_block, read_blocks
from SWMotion import dot, scale, vector


def teeth(nodes, radius):
    """Count equally spaced tip intervals. A seam can bisect a single tip."""
    by_id = {node.index: node for node in nodes}
    outer = set()
    angles = set()
    for node in nodes:
        d = node.values
        if node.name == "CYLINDER" and nd.near(d["radius"], radius) and math.hypot(*d["pvec"][:2]) < 1e-8:
            check(abs(abs(d["axis"][2]) - 1) < 1e-8)
            outer.add(d["sense"] == by_id[d["owner"]].values["sense"])
        if node.name == "POINT":
            x, y, _ = d["pvec"]
            if nd.near(math.hypot(x, y), radius):
                angles.add(round(math.atan2(y, x) % math.tau, 8))
    check(len(outer) == 1 and 8 <= len(angles) <= 4096)
    angles = sorted(angles)
    gaps = [(b - a) % math.tau for a, b in zip(angles, angles[1:] + angles[:1])]
    largest = max(gaps)
    tips = [a for a, gap in zip(angles, gaps) if abs(gap - largest) < 1e-6]
    count = len(tips)
    check(count >= 4 and 2 * count <= len(angles) <= 2 * count + 1)
    check(all(abs((b - a) % math.tau - math.tau / count) < 1e-6 for a, b in zip(tips, tips[1:] + tips[:1])))
    return count, outer.pop()


def read_part(path, radius):
    raw = path.read_bytes()
    data = nd.unpack(find_block(read_blocks(raw), LOCAL), 64 * 1024**2)
    ((_, _, body),) = geo.bodies(data)
    return teeth(geo.parse(body), radius)


def axis_offset(point, axis, pose):
    check(abs(abs(dot(axis, pose[6:9])) - 1) < 1e-8)
    local = vector(point, pose[9:12])
    return math.hypot(*vector(local, scale(axis, dot(local, axis))))


def pair(joint, tree, paths):
    # Use model references in the active configuration, not matching filenames by a prefix.
    root = ET.fromstring(tree)
    files = nd.tree_files(root)
    models = {m.get("id"): files.get(m.get("swFileRef")) for m in root.findall("./{*}swModelList/{*}swModel")}
    refs = motion.references(tree)
    a, b, radii = joint.selection
    check(len(joint.paths) == 2 and len(radii) == 2)
    wheels = []
    for path, axis, pt, radius in zip(joint.paths, joint.axes, joint.points, radii, strict=True):
        ref = refs[path]
        check(axis_offset(pt, axis, motion.transform(ref)) < 1e-7)
        name = models[ref.get("swModelRef")]
        check(name and name in paths and name.endswith(".sldprt"))
        wheels.append(read_part(paths[name], radius))
    (first, out1), (second, out2) = wheels
    check((out1 or out2) and abs(first * a - second * b) < 1e-8)
    sign = -1 if out1 == out2 else 1
    return first, second, sign


def rotation(counts, driver, carrier=0.0):
    first, second, sign = counts
    check(math.isfinite(driver) and math.isfinite(carrier) and sign in (-1, 1) and min(first, second) > 0)
    return carrier + sign * first / second * (driver - carrier)


def bind(owner, paths, joints):
    gears = [j for j in joints if j.status == "ratio" and j.selection]
    if not gears:
        return
    tree = nd.tree_bytes(read_blocks(paths[owner].read_bytes()))
    for j in gears:
        try:
            j.gear = pair(j, tree, paths)
            first, second, sign = j.gear
            kind = "外啮合" if sign < 0 else "内啮合"
            j.detail = f"{kind} · 齿形与传动比吻合 · {first} 齿驱动 {second} 齿"
        except (
            KeyError,
            IndexError,
            ValueError,
            TypeError,
            ArithmeticError,
            RuntimeError,
            ImportError,
            OSError,
            nd.struct.error,
            nd.zlib.error,
        ):
            continue


def angle(before, after, axis):
    check(
        motion.close(before[6:9], after[6:9]) and motion.close(before[9:12], after[9:12]),
        "齿轮轴线或中心变化，停止保存。",
    )
    from NativeRecognition import cross

    return math.atan2(dot(axis, cross(before[:3], after[:3])), dot(before[:3], after[:3]))


def verify(owner, paths, folder, joints):
    """Reject an output if a selected tooth count, centre or phase has changed."""
    gears = [j for j in joints if j.status == "ratio" and j.selection]
    if not gears:
        return []
    destinations = {key: folder / file.name for key, file in paths.items()}
    bind(owner, paths, gears)
    checked = []
    original = motion.references(nd.tree_bytes(read_blocks(paths[owner].read_bytes())))
    tree = nd.tree_bytes(read_blocks(destinations[owner].read_bytes()))
    current = motion.references(tree)
    for joint in gears:
        if joint.gear is None:
            continue
        check(joint.gear == pair(joint, tree, destinations), "齿轮的齿数或传动关系发生变化。")
        driver, follower = [
            angle(motion.transform(original[k]), motion.transform(current[k]), joint.axes[0])
            for k in joint.paths
        ]
        expected = rotation(joint.gear, driver)
        check(abs(follower - expected) < 1e-8, "齿轮转角与原传动关系冲突。")
        checked.append(
            dict(owner=paths[owner].name, name=joint.name, teeth=joint.gear, driver=driver, driven=expected)
        )
    return checked
