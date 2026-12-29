"""Read placed part meshes for assemblies saved without a tessellation directory.

StepRelay's unmodified zipapp handles cached assemblies. For an instance tree
without a directory, keep one mesh per distinct part and instance it in SceneKit.
"""
from pathlib import Path
import json
import math
import re
import runpy
import sys
import warnings
from xml.etree import ElementTree as ET

ARCHIVE = Path(__file__).with_name("StepRelayNative.pyz")
sys.path.insert(0, str(ARCHIVE))
from sldprt.assembly import IDENTITY, AssemblyError, compose, rigid_transform
from sldprt.blocks import find_block, read_blocks
from sldprt.readers import load_mesh, UnsupportedFormat
from sldprt.savedmesh import iter_tables, mesh_from_tables

relay = runpy.run_path(str(ARCHIVE))


class DisplayLists:
    """Find local-coordinate strips saved with an assembly, not its refs.

    The serialized path records delimit component data. Use the file's leaf
    name only. A matching model envelope is required, including for mirrors.
    """
    def __init__(self, blocks):
        self.block = find_block(blocks, "Contents/DisplayLists")
        self.data = None
        self.sections = {}

    def index(self):
        self.data = self.block.inflate()
        markers = []
        for match in re.finditer(b"\xff\xfe\xff", self.data):
            i = match.end()
            if i + 3 > len(self.data):
                continue
            size = self.data[i]
            i += 1
            if size == 255:
                size = int.from_bytes(self.data[i:i+2], "little")
                i += 2
            if not 7 <= size <= 4096:
                continue
            end = i + 2*size
            if self.data[end-14:end].lower() not in (".sldprt".encode("utf-16le"), ".sldasm".encode("utf-16le")):
                continue
            name = self.data[i:end].decode("utf-16le", "replace").replace(chr(92), "/").rsplit("/", 1)[-1]
            markers.append((match.start(), name.casefold()))
        for i, (offset, name) in enumerate(markers):
            stop = markers[i+1][0] if i+1 < len(markers) else len(self.data)
            self.sections.setdefault(name, []).append((offset, stop))

    def mesh(self, key, model):
        if not self.block or self.block.expanded > 512 * 1024**2:
            return None
        bounds = [float(x)*1000 for x in model.get("swBoundingBox", "").split()]
        if len(bounds) != 6 or not all(math.isfinite(x) for x in bounds):
            return None
        if self.data is None:
            self.index()
        for start, stop in self.sections.get(key, []):
            section = self.data[start:stop]
            tables = list(iter_tables(section))
            if not tables or sum(t.triangles for t in tables) > 2_000_000:
                continue
            mesh = mesh_from_tables(section, tables)
            # Reject positions in a different local frame. SolidWorks bounds
            # may include construction geometry outside the display mesh.
            if not mesh.triangles or not all(
                bounds[k] - 0.20 <= p[k] <= bounds[k+3] + 0.20
                for p in mesh.vertices for k in range(3)
            ):
                continue
            return mesh.weld(1e-4)
        return None


def inspect(source, output, library):
    raw = source.read_bytes()
    blocks = read_blocks(raw)
    tree = find_block(blocks, "swXmlContents/COMPINSTANCETREE")
    if not tree or find_block(blocks, "FaceTessellations/Directory"):
        return relay["inspect"](source, output, library)
    if tree.expanded > 32 * 1024**2:
        raise ValueError("装配树超过读取上限")
    root = ET.fromstring(tree.inflate())
    files = {f.get("id"): f for f in root.findall("./{*}swHeader/{*}swFile")}
    models = {m.get("id"): m for m in root.findall("./{*}swModelList/{*}swModel")}
    configs = root.findall("./{*}swConfigurationList/{*}swConfiguration")
    if not configs:
        raise ValueError("没有可用的装配配置")
    active = next((c for c in configs if c.get("swMostRecentConfiguration") == "YES"), configs[0])
    resolver = relay["References"](source.parent, library)
    embedded = {b.name.split("/")[-1].casefold(): b for b in blocks if b.name.startswith("ImportedComp/")}
    output.mkdir()
    image = relay["_preview"](blocks)
    if image:
        (output / "preview.png").write_bytes(image)
    items, missing = [], []
    info = dict(sourceSHA256=relay["sha"](raw), items=items, missing=missing, unplaced=0,
                suppressed=0, warnings=[], properties={}, configurations=[active.get("swName") or "默认"])
    with warnings.catch_warnings(record=True) as messages:
        try:
            relay["check_supported"](source)
            info["properties"] = relay["read_properties"](source)
        except (ValueError, KeyError, RuntimeError) as e:
            info["warnings"].append(str(e)[:180])
        info["warnings"].extend(str(w.message)[:180] for w in messages)

    display = DisplayLists(blocks)
    cache = {}
    instances = 0
    total = 0

    def component(name, model):
        nonlocal total
        key = (name.casefold(), model.get("swConfigurationName"), model.get("swBoundingBox"))
        if key in cache:
            return cache[key]
        if len(cache) >= 2500:
            raise ValueError("零件数量超过读取上限")
        cache[key] = None
        try:
            entry = embedded.get(key[0])
            data = entry.inflate() if entry and entry.expanded <= 256*1024**2 else resolver(name)
            mesh = None
            if data:
                try:
                    mesh = load_mesh(name, data)
                except (UnsupportedFormat, ValueError, RuntimeError, IndexError):
                    pass
            if not mesh:
                mesh = display.mesh(key[0], model)
            if not mesh or not all(math.isfinite(x) for point in mesh.vertices for x in point):
                return None
            packed = relay["packed"](mesh)
        except (ValueError, RuntimeError, OSError, IndexError, AssemblyError, KeyError, UnsupportedFormat):
            return None
        total += len(packed)
        if total > 512*1024**2:
            raise ValueError("零件网格合计超过 512 MB")
        index = len(cache) - 1
        (output / f"{index}.mesh").write_bytes(packed)
        cache[key] = dict(meshIndex=index, vertices=len(mesh.vertices), triangles=len(mesh.triangles))
        return cache[key]

    def skipped(key):
        info["unplaced"] += 1
        if key not in missing:
            missing.append(key)

    def place(model_id, parent, path, hidden, stack):
        nonlocal instances
        if model_id in stack or len(stack) > 24 or model_id not in models:
            skipped(path)
            return
        refs = models[model_id].findall("{*}swReference")
        if not refs:
            skipped(path or source.name)
        for ref in refs:
            instances += 1
            if instances > 30000:
                raise ValueError("装配实例过多")
            if ref.get("swSuppressed") == "YES":
                info["suppressed"] += 1
                continue
            child = ref.get("swModelRef")
            title = (ref.get("swName") or "零件") + "-" + (ref.get("swReferenceNumber") or "?")
            label = path + "/" + title if path else title
            try:
                local, _ = rigid_transform(ref.get("swTransform"))
                world = compose(local, parent)
            except (AssemblyError, ValueError):
                skipped(label)
                continue
            visible_off = hidden or ref.get("swHidden") == "YES"
            file = files.get(models[child].get("swFileRef")) if child in models else None
            if file is None:
                skipped(label)
                continue
            if file.get("swDocType") == "ASSEMBLY":
                place(child, world, label, visible_off, stack | {model_id})
                continue
            name = (file.get("swPath") or "").replace(chr(92), "/").rsplit("/", 1)[-1]
            part = component(name, models[child]) if name.lower().endswith(".sldprt") else None
            if part:
                items.append(dict(part, label=label, hidden=visible_off, placement=world))
            else:
                skipped(name or label)

    place(active.get("swModelRef"), IDENTITY, "", False, set())
    if not items and not image:
        raise ValueError("装配体没有可读的缓存，请指定引用零件目录。")
    if relay["sha"](source.read_bytes()) != info["sourceSHA256"]:
        raise ValueError("读取期间装配文件已改变，请重新打开。")
    (output / "result.json").write_text(json.dumps(info, ensure_ascii=False), encoding="utf8")


if __name__ == "__main__":
    try:
        inspect(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]) if len(sys.argv) > 4 else None)
    except Exception as exc:
        sys.exit(f"{type(exc).__name__}: {str(exc)[:300]}")
