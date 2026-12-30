"""Cache only inferred UI labels and measurements. A write always re-parses native geometry."""

import hashlib
import json
import os
import struct
import tempfile
from functools import lru_cache
from pathlib import Path

from NativeDepth import check, digest


@lru_cache(maxsize=1)
def revision():
    root = Path(__file__).resolve().parent
    state = hashlib.sha256()
    for path in sorted(root.glob("Native*.py")):
        state.update(path.read_bytes())
    from NativeFeatureReader import reader

    exe = reader()
    if exe:
        state.update(exe.read_bytes())
    state.update((root / "SWProfile.py").read_bytes())
    return state.digest()


def describe(raw, history, display=None, *, source=None):
    import NativeImported

    # The same embedded component may have different display data in different owners.
    h = hashlib.sha256(revision())
    h.update(b"source" if source is not None else b"recovered")
    h.update(raw)
    if display:
        h.update(display)
    path = Path(tempfile.gettempdir()) / "studio.aerocrafter.AxisCAD.measures" / (h.hexdigest() + ".json")
    result = None
    try:
        if path.is_file() and not path.is_symlink() and path.stat().st_size < 1024 * 1024:
            record = json.loads(path.read_bytes())
            if record == {}:
                return {}
            if record["measurement"]["sha"] == digest(raw) and isinstance(record["rows"], list):
                result = record
    except (OSError, ValueError, TypeError, KeyError):
        pass
    if result is None:
        rows = list(history)
        try:
            if source is None:
                entry = NativeImported.annotate(raw, rows, display)
            else:
                from NativeDimensions import discover

                try:
                    entry = discover(raw, rows)
                    check(entry.get("fields"))
                except (ValueError, struct.error):
                    from NativeOriginal import controls

                    entry = controls(source, raw, rows)
            result = dict(measurement=entry, rows=rows[len(history) :])
        except ValueError:
            result = {}
        try:
            path.parent.mkdir(exist_ok=True, mode=0o700)
            if not path.parent.is_symlink() and path.parent.stat().st_uid == os.getuid():
                with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
                    out.write(json.dumps(result, ensure_ascii=False, allow_nan=False).encode())
                os.replace(out.name, path)
        except (ValueError, OSError):
            pass
    if not result:
        return {}
    check(all(isinstance(row, dict) and row.get("state") == "active" for row in result["rows"]))
    history.extend(result["rows"])
    return result["measurement"]
