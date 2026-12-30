"""Resolve editable content before the app exposes a native document tab."""

import json
import math
import struct
import sys
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import Native2025 as writer
import NativeDepth as depth
import SWArchive2025 as archive


def original_ring(source, data, spec):
    """Permit a dimensional save only for the layouts the original editor can verify."""
    from NativeDimensions import controls, geometry
    from NativeFeatureReader import records

    if spec["kind"] != "tube":
        return None
    shape = depth.profile(data)
    depth.checked_tree(source, shape)
    rows = records([source])[str(source)]
    fields = {field["key"]: field["mm"] for field in controls(shape, rows)}
    depth.check(set(fields) == {"diameter", "bore", "height"})
    for field, key in (("diameter", "diameter"), ("bore", "bore"), ("height", "depth")):
        depth.check(math.isclose(fields[field], spec[key], abs_tol=1e-7))
    result = dict(values=fields)
    materials = [r["name"] for r in rows if r["type"] == "moMaterialFolder_c" and r["state"] == "active"]
    if len(materials) == 1:
        cfg = geometry(data)[depth.CONFIG]
        for offset in (-743, -473, -469):
            props = depth.doubles(cfg, len(cfg) + offset - 8, 7)
            if not depth.near(props[1], shape.mass(shape.height, 1)[1]):
                continue
            density = props[3] / props[1]
            if 0 < density < 1e6 and depth.similar(props, shape.mass(shape.height, density)):
                result["material"] = dict(name=materials[0], density=round(density / 1000, 12))
                break
    return result


def editable(source, destination):
    """An invalid or outdated private design must not be used as a current solid."""
    ext = source.suffix.lower()
    if ext not in (".sldprt", ".sldasm") or not source.is_file() or source.stat().st_size >= 256 * 1024**2:
        return None
    raw = source.read_bytes()
    sha = depth.digest(raw)
    rows = archive.directory(raw)[3]
    if archive.named_record(raw, rows, archive.DESIGN):
        # This checks the active native streams and every referenced component.
        writer.restore(source, destination)
        versions = [year for code, year in [(17000, 2024), (18000, 2025)]
                    if archive.named_record(raw, rows, f"_MO_VERSION_{code}/History")]
        result = dict(sha=sha, version=versions[0] if len(versions) == 1 else None)
        if ext == ".sldasm":
            hashes = json.loads(archive.get_design(raw))["references"]
            result["references"] = {f"P{i:05d}.SLDPRT": value for i, value in enumerate(hashes, start=1)}
    elif ext == ".sldprt" and len(raw) <= 32 * 1024**2:
        import NativeSimple

        try:
            spec = NativeSimple.reconstruct(source, raw)
        except (ValueError, KeyError, IndexError, OSError, RuntimeError, ArithmeticError, struct.error, zlib.error):
            import NativeReplay
            plan = NativeReplay.plan(source, raw, destination.with_suffix(destination.suffix + ".brep"))
            depth.check(depth.digest(source.read_bytes()) == sha, "读取期间文件已更改。")
            return dict(sha=sha, replay=plan)
        result = dict(sha=sha, extrusion=spec)
        try:
            result["ring"] = original_ring(source, raw, spec)
        except (ValueError, KeyError, IndexError, OSError, RuntimeError, ImportError, ArithmeticError,
                struct.error, zlib.error):
            # Reconstruction is independent of an in-place writer for this layout.
            pass
    else:
        return None
    depth.check(depth.digest(source.read_bytes()) == sha, "读取期间文件已更改。")
    return result


if __name__ == "__main__":
    try:
        print(json.dumps(editable(Path(sys.argv[2]), Path(sys.argv[3])), ensure_ascii=False, allow_nan=False))
    except Exception as error:
        # The caller retains the original part/assembly inspector as a fallback.
        sys.exit(str(error)[:180] or "无法验证原文件的可编辑特征。")
