"""Edit closed cylindrical bands between planar shoulders on a native part."""

import math
import struct
from dataclasses import replace

import NativeBores as b
import NativeDepth as nd
from NativeDepth import check, doubles, near, similar


def circle_offset(xt, node):
    c = node.name == "CIRCLE"
    pt = node.values["centre" if c else "pvec"]
    k = xt.find(struct.pack(">3d", *pt), node.start, node.end)
    at = k + (72 if c else 48)
    check(k >= node.start and at + 8 <= node.end and near(doubles(xt, at, 1, ">")[0], node.values["radius"]))
    return at


def bands(xt, nodes, boxes, env, *, by_face=False, allow_envelope=False):
    lookup = {n.index: n for n in nodes}
    # One infinite cylindrical surface can be shared by separated
    # faces on both sides of a through cut. Keep the rims face-specific.
    for item in nodes:
        if item.name != ("FACE" if by_face else "CYLINDER"):
            continue
        try:
            node = lookup[item.values["surface"]] if by_face else item
            if node.name != "CYLINDER":
                continue
            d = node.values
            face = item.values if by_face else lookup[d["owner"]].values
            center = d["pvec"]
            r = d["radius"]
            axis = next(i for i, x in enumerate(d["axis"]) if near(abs(x), 1))
            uv = [i for i in range(3) if i != axis]
            outside = d["sense"] == face["sense"]
            if outside and not allow_envelope:
                # An external shoulder must be strictly within the part envelope.
                check(all(env[6 + i] + 1e-6 < center[i] - r < center[i] + r < env[3 + i] - 1e-6 for i in uv))
            ends = []
            offsets = [circle_offset(xt, node)]
            lp = face["loop"]
            for _ in range(2):
                loop = lookup[lp].values
                he = lookup[loop["halfedge"]].values
                check(not he["vertex"] and he["forward"] == loop["halfedge"])
                edge = lookup[he["edge"]]
                circ = lookup[edge.values["curve"]]
                check(circ.name == "CIRCLE" and near(circ.values["radius"], r))
                mate = lookup[he["other"]].values
                plane = lookup[lookup[lookup[mate["loop"]].values["face"]].values["surface"]]
                check(plane.name == "PLANE" and near(abs(plane.values["normal"][axis]), 1))
                pt = circ.values["centre"]
                check(all(near(pt[i], center[i]) for i in uv))
                ends.append(pt[axis])
                offsets.append(circle_offset(xt, circ))
                lp = loop["next"]
            check(lp == 0 and abs(ends[0] - ends[1]) > 1e-7)
            h = b.Hole(axis, min(ends), max(ends), (), center, tuple(offsets), None, outer=outside)
            check(sum(h.fits(box, r) for box in boxes) == 1)
            caps = 0
            for z in ends:
                matches = [
                    q
                    for q in boxes
                    if near(q[3 + axis], z)
                    and near(q[6 + axis], z)
                    and all(near(q[i + 3], center[i] + r) and near(q[i + 6], center[i] - r) for i in uv)
                ]
                check(len(matches) <= 1)
                caps += len(matches)
            h.cap_change = caps - 1
            h.blind = caps > 0
            yield (h, r, item.index) if by_face else (h, r)
        except (ValueError, KeyError, StopIteration, struct.error, IndexError):
            continue


def circle_group(f, sk, dim, start, limit, available, following, *, through=False):
    """An equal-radius constraint drives the entire connected set, never a subset."""
    check(dim.get("reference", "").startswith("curve "))
    index = int(dim["reference"].split()[1])
    radius = dim["value"] / 2
    ids = {index}
    for _ in range(len(sk.get("equal", []))):
        for pair in sk.get("equal", []):
            if ids.intersection(pair):
                ids.update(pair)
    check(0 < len(ids) <= 32)
    circles = {j: (x, y) for j, x, y, size in sk["circles"] if j in ids and near(size, radius)}
    check(circles.keys() == ids)
    base, u, v = sk["plane"]
    axis = next(j for j in range(3) if near(u[j], 0) and near(v[j], 0))
    result = []
    for idx in sorted(ids, key=lambda j: (j != index, j)):
        uv = circles[idx]
        check(not any(similar(uv, pt) for pt in sk.get("corners", [])))
        center = tuple(x + y * uv[0] + z * uv[1] for x, y, z in zip(base, u, v))
        hits = []
        for pos in range(start, limit - 16):
            xx, yy = doubles(f, pos, 2)
            if (
                abs(xx - uv[0]) > 1e-7
                and abs(yy - uv[1]) > 1e-7
                and near(math.hypot(xx - uv[0], yy - uv[1]), radius)
            ):
                hits.append(pos)
        check(len(hits) == 1)
        group = [
            h
            for h, size in available
            if h.axis == axis
            and near(size, radius)
            and all(near(h.center[j], center[j]) for j in range(3) if j != axis)
        ]
        check(1 <= len(group) <= (32 if through else 2))
        if through:
            # A through-all cut may continue past another cut or through
            # several solids. In this path each face has a verified creator.
            check(all(not h.outer for h in group))
        elif len(group) == 2:
            check(
                near(group[0].start, -group[1].end)
                and near(group[0].end, -group[1].start)
                and any(
                    q["type"] in ("moMirrorSolid_c", "moMirrorPattern_c", "moSplit_c")
                    and q["state"] == "active"
                    for q in following
                )
            )
        else:
            check(group[0].start - 1e-8 <= center[axis] <= group[0].end + 1e-8)
        result.extend(replace(h, uv=uv, witness=hits[0] if j == 0 else None) for j, h in enumerate(group))
    check(len({h.outer for h in result}) == 1 and len({h.offsets for h in result}) == len(result))
    return result


def radial(raw, history):
    check(len({i["config"] for i in history}) == 1)
    data = b.geometry(raw)
    f = data[nd.FEATURES]
    xt, nodes, _, _ = b.analytic(data[nd.BODY], multiple=True)
    boxes = [doubles(data[nd.DISPLAY], t.end + 12, 10) for t in nd.iter_tables(data[nd.DISPLAY])]
    env = doubles(data[nd.LW], 4, 10)
    check(len(boxes) == sum(n.name == "FACE" for n in nodes))
    available = list(bands(xt, nodes, boxes, env))
    check(available)
    features = [q for q in history if "Folder" not in q["type"]]
    cuts = []
    for i, sk in enumerate(features[:-1]):
        ft = features[i + 1]
        if sk["state"] != "active" or not sk.get("plane") or ft["state"] == "suppressed":
            continue
        turn = ft["type"] == "moRevolution_c"
        if not turn and ft["type"] not in (
            "moICE_c",
            "moExtrusion_c",
            "moCut_c",
            "?moICE_c|moMirrorPattern_c",
        ):
            continue
        for d in sk["dimensions"]:
            if (
                d.get("role") != "driving"
                or d.get("kind") != ("double distance" if turn else "diameter")
                or d.get("unit") != "m"
            ):
                continue
            try:
                r = d["value"] / 2
                check(r > 1e-5)
                a = b.feature_start(f, sk)
                end = b.feature_start(f, ft)
                check(a < end < a + 200000)
                at, dim = b.driver(f, a, end, d)
                base, u, v = sk["plane"]
                if turn:
                    check(similar(base, (0, 0, 0)) and similar(u, (1, 0, 0)) and similar(v, (0, 1, 0)))
                    uv = (0.0, 0.0)
                    axis = 1
                    center = base
                    corners = [pt for pt in sk["corners"] if near(pt[0], -r)]
                    check(len(corners) == 4 and len({round(pt[1], 10) for pt in corners}) == 2)
                    ends = sorted({round(pt[1], 10) for pt in corners})
                    points = []
                    for val in ends:
                        hits = [p for p in range(a, at - 16) if similar(doubles(f, p, 2), (-r, val))]
                        check(len(hits) == 1)
                        points.append(hits[0])
                    witness = tuple(points)
                    group = [
                        h
                        for h, size in available
                        if h.axis == axis
                        and near(size, r)
                        and all(near(h.center[j], center[j]) for j in range(3) if j != axis)
                        and similar((h.start, h.end), ends)
                    ]
                    check(len(group) == 1)
                    holes = [replace(group[0], uv=uv, witness=witness)]
                else:
                    holes = circle_group(f, sk, d, a, at, available, features[i + 2 :])
                label = "轴段直径" if turn else "台阶外径" if holes[0].outer else "内孔直径"
                if len(holes) > 1:
                    label += f" × {len(holes)}"
                param = b.field("C" + sk["number"] + d["name"], sk, d["name"], label, d["value"] * 1000)
                cuts.append(b.Cut(param, holes, at, dim, r, d["value"]))
            except (ValueError, KeyError, IndexError, StopIteration, OverflowError, struct.error):
                continue
    check(cuts)
    if sum(n.name == "BODY" for n in nodes) > 1:
        b.solid(data[nd.BODY], multiple=True)
    return b.Perforated(cuts, env, b.signature(boxes))
