"""Read the original sketch tree, including locally embedded components."""

import math
import platform
import re
import struct
import subprocess
import tempfile
from pathlib import Path

from NativeDepth import unpack
from sldprt.blocks import SIGNATURE, Block, _unswap, read_blocks

KIT = Path.home() / "Library/Application Support/studio.aerocrafter.AxisCAD/FeatureReader/82a1ac8"
HERE = Path(__file__).resolve().parent


def reader():
    if platform.system() == "Darwin" and int(platform.mac_ver()[0].split(".")[0]) >= 26:
        # Only the bundled executable is used by an installed app.
        folder = HERE.parent / "Helpers" if HERE.parent.name == "Contents" else KIT
        path = folder / "AxisFeatureReader"
        if path.is_file():
            return path
    return None


def embedded_parts(raw):
    # The legacy block list omits names containing non-ASCII characters.
    # Never use a stored path as a host filesystem path.
    result = {}
    for match in re.finditer(re.escape(SIGNATURE), raw):
        i = match.start()
        if i + 26 > len(raw):
            continue
        kind, crc, size, expanded, count = struct.unpack_from("<5I", raw, i + 6)
        start = i + 26 + count
        if not (12 < count <= 1024 and start + size <= len(raw) and 0 < expanded <= 32 * 1024**2):
            continue
        name = _unswap(raw[i + 26 : start])
        if not name.startswith(b"ImportedComp/"):
            continue
        try:
            leaf = name[13:].decode("utf8").casefold()
        except UnicodeError:
            continue
        if leaf.endswith(".sldprt") and not any(x in leaf for x in ("/", chr(92), "\0")):
            block = Block("ImportedComp/" + leaf, i, start, size, expanded, kind, crc, raw)
            result[leaf] = None if leaf in result else block
    return {k: v for k, v in result.items() if v}


def sketch_edge(row):
    def point(index):
        coords = [round(float(x) * 1000, 9) for x in row[index].split()]
        if len(coords) != 2 or not all(math.isfinite(x) and abs(x) < 1e5 for x in coords):
            raise ValueError
        return coords

    kind = row[3]
    if kind == "line":
        a, b = point(4), point(5)
        if math.dist(a, b) <= 1e-6:
            raise ValueError
        return a + b
    if kind == "circle":
        center = point(4)
        r = float(row[5]) * 1000
        if not 0.0002 < r < 1e5:
            raise ValueError
        a = [center[0] + r, center[1]]
        return a + a + center + [0]
    if kind == "arc":
        c, a, b = point(4), point(5), point(6)
        if (
            row[7] not in ("clockwise", "counterclockwise")
            or math.dist(a, c) <= 0.0002
            or abs(math.dist(a, c) - math.dist(b, c)) >= 1e-5
            or math.dist(a, b) < 1e-6
        ):
            raise ValueError
        return a + b + c + [int(row[7] == "clockwise")]
    raise ValueError


def planar_spline(row, index):
    degree = int(row[4])
    knots = list(map(float, row[5].split()))
    poles = [list(map(float, item.split())) for item in row[6].split(",")]
    points = [list(map(float, item.split())) for item in row[7].split(",") if item.strip()]
    if not (
        1 <= degree < len(poles) <= 4096
        and degree <= 25
        and len(knots) == len(poles) + degree + 1
        and knots == sorted(knots)
        and all(math.isfinite(x) for x in knots)
        and knots[degree] < knots[-degree - 1]
        and all(len(v) == 3 and v[2] > 0 for v in poles)
        and all(len(q) == 2 for q in points)
        and all(math.isfinite(x) and abs(x) < 1e5 for row in poles + points for x in row)
    ):
        raise ValueError
    return dict(
        index=index, degree=degree, knots=knots, poles=poles, points=points, guide=row[2] == "construction"
    )


def parse(text, *, wires=False):
    result, ids = {}, {}
    config = ""
    for line in text.splitlines():
        row = line.split("\t")
        if len(row) < 2:
            continue
        tag, number = row[:2]
        if tag == "file":
            data = result[number] = []
            config, ids = "", {}
        elif tag == "configuration" and len(row) > 2:
            config, ids = row[2], {}
        elif tag == "feature" and len(row) >= 5 and result:
            entry = {
                "number": number,
                "name": row[2],
                "type": row[3],
                "state": row[4],
                "config": config,
                "dimensions": [],
                "relations": 0,
                "curves": 0,
            }
            data.append(entry)
            ids[number] = entry
        elif number in ids:
            entry = ids[number]
            if tag == "sketch" and len(row) == 5:
                try:
                    plane = [tuple(map(float, a.split())) for a in row[2:]]
                    if all(len(v) == 3 and all(math.isfinite(x) for x in v) for v in plane):
                        entry["plane"] = plane
                except ValueError:
                    pass
            elif tag in ("relation", "curve"):
                if wires and tag == "curve":
                    # References use the full record sequence, which can also
                    # contain text. Never index the compacted line/arc list
                    # with a reference number from the original sketch.
                    if len(row) >= 6 and row[3] == "text":
                        entry.setdefault("texts", []).append({"index": entry["curves"], "value": row[5]})
                    elif len(row) >= 8 and row[3] == "spline":
                        try:
                            spline = planar_spline(row, entry["curves"])
                            entry.setdefault("splines", []).append(spline)
                        except (ValueError, IndexError, ArithmeticError):
                            entry["partial"] = True
                    else:
                        try:
                            segment = sketch_edge(row)
                            entry.setdefault("segments", []).append(segment)
                            entry.setdefault("guides", []).append(row[2] == "construction")
                            entry.setdefault("segmentIDs", []).append(entry["curves"])
                        except (ValueError, IndexError, ArithmeticError):
                            entry["partial"] = True
                if tag == "curve" and len(row) >= 6 and row[2:4] == ["-", "line"]:
                    for coordinate in row[4:6]:
                        try:
                            x, y = map(float, coordinate.split())
                            if math.isfinite(x) and math.isfinite(y):
                                entry.setdefault("corners", []).append((x, y))
                        except ValueError:
                            continue
                if tag == "curve" and len(row) >= 6 and row[2:4] == ["-", "circle"]:
                    try:
                        x, y = map(float, row[4].split())
                        radius = float(row[5])
                        if all(math.isfinite(a) for a in (x, y, radius)):
                            entry.setdefault("circles", []).append((entry["curves"], x, y, radius))
                    except ValueError:
                        pass
                if tag == "relation" and len(row) >= 4 and row[2] in ("same length", "patterned"):
                    entry.setdefault("equal", []).append(
                        [int(k) for k in re.findall(r"curve ([0-9]+)", row[3])]
                    )
                if (
                    tag == "relation"
                    and len(row) >= 4
                    and row[2] == "symmetric"
                    and row[3].startswith("curve ")
                ):
                    # Two entities, then the construction line of symmetry.
                    entry.setdefault("equal", []).append(
                        [int(k) for k in re.findall(r"curve ([0-9]+)", row[3])[:2]]
                    )
                entry[tag + "s"] += 1
            elif tag == "dimension" and len(row) >= 5 or tag == "sketch dimension" and len(row) >= 8:
                sketch = tag == "sketch dimension"
                key, raw, unit = row[5:8] if sketch else row[2:5]
                try:
                    value = float(raw)
                except ValueError:
                    continue
                if math.isfinite(value):
                    dim = {"name": key, "value": value, "unit": unit}
                    if sketch:
                        dim.update(
                            role=row[3],
                            kind=row[2],
                            reference=row[4] if re.fullmatch(r"curve [0-9]+", row[4]) else "",
                        )
                    entry["dimensions"].append(dim)
    return result


def records(paths, *, wires=False):
    exe = reader()
    if not exe:
        return {}
    result = {}
    for start in range(0, len(paths), 24):
        batch = paths[start : start + 24]
        try:
            out = subprocess.run(
                [exe, "--dimensions", "--sketches", *batch], capture_output=True, check=False, timeout=40
            )
            if out.returncode and len(batch) > 1:
                for p in batch:
                    result.update(records([p], wires=wires))
            elif not out.returncode:
                result.update(parse(out.stdout.decode("utf8", "replace"), wires=wires))
        except (OSError, subprocess.SubprocessError):
            continue
    return result


def catalog(source, info, embedded=None):
    if not reader():
        return
    from NativeLinks import describe

    if source.suffix.lower() == ".sldprt":
        found = records([source], wires=True).get(str(source))
        if found:
            info["history"] = found
            key = source.name.casefold()
            info["lineage"] = describe(source, {key: source}, {key: found})
        return
    refs = {}
    for item in info["items"]:
        if item.get("component"):
            refs[item["component"]] = item.get("part")
    if not refs or len(refs) > 1000:
        return
    with tempfile.TemporaryDirectory() as tmp:
        files = {}
        used = 0
        for name, path in refs.items():
            if path and Path(path).is_file() and not Path(path).is_symlink():
                files[name] = Path(path)
            elif embedded and name in embedded and used + embedded[name].expanded <= 128 * 1024**2:
                try:
                    data = unpack(embedded[name], 32 * 1024**2)
                except ValueError:
                    continue
                if not read_blocks(data):
                    continue
                local = Path(tmp) / f"embedded-{len(files)}.SLDPRT"
                local.write_bytes(data)
                files[name] = local
                used += len(data)
        data = records(list(dict.fromkeys(files.values())), wires=True)
        info["catalog"] = {k: data[str(v)] for k, v in files.items() if data.get(str(v))}
        info["lineage"] = describe(source, files, info["catalog"])
