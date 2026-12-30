"""Edit a named, fillet-ended cylindrical extrusion in the active configuration."""

import math
import struct
from dataclasses import dataclass, replace

import NativeBores as bores
import NativeBodyEdit as body
import NativeDepth as nd
import NativeEndFace as cap
import NativeExtruded as prism
import NativeGeometry as geom
from NativeDepth import check, near, similar, doubles, put


@dataclass
class Shank(bores.Perforated):
    config: int = 0
    name: str = ""
    feature: dict = None
    dim: dict = None
    axis: int = 0
    sign: int = 0
    radius: float = 0.0
    fillet: float = 0.0
    length: float = 0.0
    entities: tuple = ()
    positions: tuple = ()

    def displacement(self, after, local, axis, kind):
        d = [0.0, 0.0, 0.0]
        if (
            kind in ("coincident", "distance")
            and abs(abs(axis[self.axis]) - 1.0) < 1.0e-8
            and abs(local[self.axis] - self.sign * self.length) < 1e-8
        ):
            d[self.axis] = self.sign * (after.length - self.length)
        return tuple(d)

    @property
    def field(self):
        return dict(
            key="ES" + str(self.config) + "." + self.feature["number"],
            name=self.dim["name"],
            feature=self.feature["number"],
            title="轴段长度",
            mm=round(self.length * 1e3, 7),
            configuration=self.name,
        )

    def reshape(self, data, after):
        from NativeParameters import no_inversions

        out = bytearray(data)
        j = self.axis
        end = self.sign * self.length
        start = self.sign * (self.length - self.fillet)
        delta = self.sign * (after.length - self.length)
        seen = 0
        for t, b in prism.table_boxes(data):
            lo, hi = list(b[6:9]), list(b[3:6])
            origin = lo[j] if self.sign < 0 else hi[j]
            if self.sign * origin < 1.0e-7:
                continue
            check(near(origin, end) or near(origin, start))
            seen += 1
            first, count = t.descriptors[1]
            for at in range(first + j * 4, first + j * 4 + 12 * count, 12):
                value = struct.unpack_from("<f", data, at)[0]
                weight = max(0.0, min(1.0, value / start))
                if weight > 0.99999:
                    weight = 1.0
                struct.pack_into("<f", out, at, value + delta * weight)
            for side in (lo, hi):
                if near(side[j], start) or near(side[j], end):
                    side[j] += delta
                else:
                    check(near(side[j], 0.0))
            put(out, t.end + 12, *nd.bounds(lo, hi))
        check(seen == 3, "轴端圆角与缓存几何不符。")
        no_inversions(data, bytes(out))
        return bytes(out)


def option(s, history, source):
    config = source.index
    name = source.name
    x = geom.transmit(s[nd.BODY], 0)
    nodes = geom.parse(x)
    check(sum(q.name == "BODY" for q in nodes) == 1)
    envelope = doubles(s[nd.LW], 4, 10)
    check(similar(envelope, doubles(s[nd.DISPLAY], 8, 10)))
    items = {row["number"]: row for row in history if row["config"] == name}
    lookup = {q.index: q for q in nodes}
    for sk in items.values():
        if sk.get("curves") != 1 or not sk.get("plane") or len(sk.get("circles", [])) != 1:
            continue
        try:
            op = source.owner(sk["number"])
            feat = items[op]
            check(
                feat["type"] == "moExtrusion_c"
                and feat["state"] == "active"
                and source.extrusions[op] == "blind"
            )
            (dim,) = feat["dimensions"]
            origin, u, v = sk["plane"]
            j = next(i for i in range(3) if near(u[i], 0) and near(v[i], 0))
            check(similar(origin, (0, 0, 0)))
            length = dim["value"]
            check(1e-4 < length < 1)
            _, cx, cy, r = sk["circles"][0]
            check(near(cx, 0.0) and near(cy, 0.0) and r > 1.0e-5)
            direction = next(
                sign
                for sign, level in [(1, envelope[j + 3]), (-1, envelope[j + 6])]
                if near(sign * level, length)
            )
            margin = (length - r) / 2
            check(margin > 0)
            candidates = []
            for q in nodes:
                d = q.values
                pt = d.get("centre", d.get("pvec"))
                if pt is None or pt[j] * direction <= margin:
                    continue
                check(all(near(pt[i], 0.0) for i in range(3) if i != j))
                candidates.append(q)
            check(sorted(q.name for q in candidates) == ["CIRCLE", "CIRCLE", "CYLINDER", "PLANE", "TORUS"])
            tip = next(q.values for q in candidates if q.name == "TORUS")
            fillet = tip["minor_radius"]
            check(
                0 < fillet < min(r, length)
                and near(tip["major_radius"] + fillet, r)
                and near(tip["centre"][j] * direction, length - fillet)
            )
            radii = []
            for q in candidates:
                d = q.values
                if q.name == "PLANE":
                    check(
                        op in source.faces[d["owner"]]
                        and near(abs(d["normal"][j]), 1)
                        and near(d["pvec"][j] * direction, length)
                    )
                if q.name == "CYLINDER":
                    check(
                        op in source.faces[d["owner"]] and near(d["radius"], r) and near(abs(d["axis"][j]), 1)
                    )
                    check(lookup[d["owner"]].values["sense"] == d["sense"])
                if q.name == "CIRCLE":
                    radii.append((d["radius"], d["centre"][j] * direction))
            check(
                similar(sorted(radii)[0], (r - fillet, length))
                and similar(sorted(radii)[1], (r, length - fillet))
            )
            positions = cap.parameter(s[nd.FEATURES], feat, dim)
            return Shank(
                [],
                envelope,
                bores.signature([b for t, b in prism.table_boxes(s[nd.DISPLAY])]),
                config=config,
                name=name,
                feature=feat,
                dim=dim,
                axis=j,
                sign=direction,
                radius=r,
                fillet=fillet,
                length=length,
                entities=tuple(q.index for q in candidates),
                positions=positions,
            )
        except (ValueError, StopIteration, KeyError, IndexError, struct.error):
            continue
    raise ValueError("此轴段没有可验证的圆角端面。")


def find(raw, history, sources):
    import NativeOriginal

    matches = []
    for source in sources:
        try:
            s = NativeOriginal.payload(raw, source.index)
            matches.append((option(s, history, source), s))
        except ValueError:
            continue
    check(len(matches) == 1, "显示几何没有对应到唯一的原配置。")
    return matches[0]


def change(raw, history, sources, fields):
    before, s = find(raw, history, sources)
    check(set(fields) == {before.field["key"]})
    length = fields[before.field["key"]] / 1000
    delta = length - before.length
    check(not near(delta, 0) and before.radius < length < 1.0)
    lo = list(before.envelope[6:9])
    hi = list(before.envelope[3:6])
    (lo if before.sign < 0 else hi)[before.axis] = before.sign * length
    after = replace(before, envelope=nd.bounds(lo, hi), length=length)
    display = before.reshape(s[nd.DISPLAY], after)
    x = geom.transmit(s[nd.BODY], 0)
    out = bytearray(x)
    for q in geom.parse(x):
        if q.index not in before.entities:
            continue
        d = q.values
        pt = d.get("pvec", d.get("centre"))
        marker = struct.pack(">3d", *pt)
        at = x.find(marker, q.start, q.end)
        check(at >= q.start and x.find(marker, at + 1, q.end) == -1)
        put(out, at + 8 * before.axis, pt[before.axis] + before.sign * delta, endian=">")
    block = body.encode(s[nd.BODY], out)
    props = body.compare(
        s[nd.BODY], block, math.pi * before.radius**2 * delta, math.tau * before.radius * delta, precise=True
    )
    f = bytearray(s[nd.FEATURES])
    for pos, sign in before.positions:
        put(f, pos, sign * length)
    patch = {
        nd.FEATURES: f,
        nd.BODY: block,
        nd.DISPLAY: display,
        nd.CONFIG: body.mass_delta(s[nd.CONFIG], [props]),
    }
    conf = "Contents/Config-" + str(before.config)
    blocks = nd.read_blocks(raw)
    for key in (nd.CONFIG, nd.LW, "Header2", nd.CONFIG + "-ModelHeader", nd.DISPLAY):
        data = patch.get(key)
        if data is None:
            data = nd.unpack(nd.find_block(blocks, key.replace(nd.CONFIG, conf)), 4 * 1024**2)
        marker = struct.pack("<10d", *before.envelope)
        if marker in data:
            patch[key] = data.replace(marker, struct.pack("<10d", *after.envelope))
    check(nd.LW in patch)
    updated = nd.rewrite(raw, {key.replace(nd.CONFIG, conf): value for key, value in patch.items()})
    before.dim["value"] = length
    restored, _ = find(updated, history, sources)
    check(restored.config == before.config and near(restored.length, length))
    return before, after, updated, history
