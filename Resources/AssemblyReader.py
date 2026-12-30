"""Read placed part meshes for assemblies saved without a tessellation directory.

StepRelay's unmodified zipapp handles cached assemblies. For an instance tree
without a directory, keep one mesh per distinct part and instance it in SceneKit.
"""
from pathlib import Path
import json
import math
import runpy
import struct
import sys
import warnings
from xml.etree import ElementTree as ET

ARCHIVE = Path(__file__).with_name("StepRelayNative.pyz")
sys.path.insert(0, str(ARCHIVE.parent))
sys.path.insert(0, str(ARCHIVE))
from NativeDepth import annotate
from NativeFeatureReader import catalog, embedded_parts
from SWAppearance import Textures, pack_display, saved_lights, strings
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
    def __init__(self, blocks, textures):
        self.textures = textures
        self.shared = {}
        self.block = find_block(blocks, "Contents/DisplayLists")
        self.data = None
        self.sections = {}

    def index(self):
        self.data = self.block.inflate()
        markers = []
        for offset, _, path in strings(self.data):
            path = path.replace(chr(92), "/")
            if not path.lower().endswith((".sldprt", ".sldasm")):
                continue
            name = path.rsplit("/", 1)[-1].casefold()
            # A file such as drive.SLDASM.SLDPRT is followed by its display
            # name drive.SLDASM. That name must not split the part record.
            if "/" not in path and markers and markers[-1][1].rsplit(".", 1)[0] == name:
                continue
            markers.append((offset, name))
        for i, (offset, name) in enumerate(markers):
            stop = markers[i+1][0] if i+1 < len(markers) else len(self.data)
            self.sections.setdefault(name, []).append((offset, stop))

    def mesh(self, key, model, *, legacy=False):
        if not self.block or self.block.expanded > 512 * 1024**2:
            return None
        bounds = [float(x) for x in model.get("swBoundingBox", "").split()]
        if len(bounds) != 6 or not all(math.isfinite(x) for x in bounds):
            return None
        if self.data is None:
            self.index()
        for start, stop in self.sections.get(key, []):
            section = self.data[start:stop]
            if not legacy:
                packed = pack_display(section, bounds, self.shared, self.textures)
                if packed:
                    return packed
                continue
            tables = list(iter_tables(section))
            if not tables or sum(t.triangles for t in tables) > 2_000_000:
                continue
            mesh = mesh_from_tables(section, tables)
            # Reject positions in a different local frame. SolidWorks bounds
            # may include construction geometry outside the display mesh.
            if not mesh.triangles or not all(
                bounds[k]*1000 - 0.20 <= p[k] <= bounds[k+3]*1000 + 0.20
                for p in mesh.vertices for k in range(3)
            ):
                continue
            return mesh.weld(1e-4)
        return None


def saved_part(raw, textures):
    block = find_block(read_blocks(raw), "Contents/DisplayLists")
    if block and block.expanded <= 256*1024**2:
        try:
            return pack_display(block.inflate(), None, {}, textures)
        except (ValueError, IndexError, OverflowError, struct.error):
            # Preserve the ordinary reader for older display layouts.
            pass
    return None


def view_basis(blocks):
    # Contents/Definition stores a row-major view rotation. Reject unfamiliar
    # headers and non-rigid bases rather than guessing the file's up axis.
    block = find_block(blocks, "Contents/Definition")
    if block and 112 <= block.expanded <= 4*1024**2:
        raw = block.inflate()
        if len(raw) >= 112:
            basis = struct.unpack_from("<9d", raw, 40)
            rows = [basis[i:i+3] for i in (0,3,6)]
            if all(abs(sum(a*b for a,b in zip(x,y)) - int(i==j)) < 1e-5
                   for i,x in enumerate(rows) for j,y in enumerate(rows)):
                return basis
    return None


def inspect(source, output, library):
    raw = source.read_bytes()
    blocks = read_blocks(raw)
    if source.suffix.lower() == ".sldprt":
        # StepRelay supplies the preview, metadata, editable fields and a
        # fallback mesh. Replace only a successful single-part display.
        try:
            relay["inspect"](source, output, library)
        except UnsupportedFormat:
            from NativeDetached import inspect as tessellate
            tessellate(source,raw,output,relay)
        result = output / "result.json"
        info = json.loads(result.read_bytes())
        textures = Textures(source.parent, library, output)
        saved = saved_part(raw, textures)
        if (saved and len(info["items"]) == 1 and info["sourceSHA256"] == relay["sha"](raw)
                and any("rgb" in group for group in saved[1]["groups"])):
            packed, details = saved
            info["items"][0].update(details, sha256=relay["sha"](packed))
            info.update(missingTextures=textures.missing, viewBasis=view_basis(blocks))
            display = find_block(blocks, "Contents/DisplayLists")
            if display:
                info["lights"] = saved_lights(display.inflate())
            (output / "0.mesh").write_bytes(packed)
        catalog(source, info)
        annotate(source, info)
        if any(entry["key"].startswith("EX") for entry in info.get("editable",{}).get(str(source),{}).get("fields", [])):
            from NativeEndFace import corrected_view
            revised = corrected_view(source, raw, info["history"])
            if revised:
                rendered = pack_display(revised, None, {}, textures)
                if rendered:
                    packed, details = rendered
                    info["items"][0].update(details,sha256=relay["sha"](packed))
                    (output / "0.mesh").write_bytes(packed)
        result.write_text(json.dumps(info, ensure_ascii=False), encoding="utf8")
        return
    tree = find_block(blocks, "swXmlContents/COMPINSTANCETREE")
    if not tree or find_block(blocks, "FaceTessellations/Directory"):
        relay["inspect"](source, output, library)
        # Cached assemblies still have real part references. Keep the original
        # occurrence meshes, and expose the same feature IDs as the part tree.
        result = output / "result.json"
        info = json.loads(result.read_bytes())
        paths = {item["part"] for item in info["items"] if item.get("part")}
        names = {}
        for path in paths:
            names.setdefault(Path(path).name.casefold(), set()).add(path)
        for item in info["items"]:
            if path := item.get("part"):
                key = Path(path).name.casefold()
                if len(names[key]) == 1:
                    item["component"] = key
        catalog(source, info)
        if relay["sha"](source.read_bytes()) != info["sourceSHA256"]:
            raise ValueError("读取期间装配文件已改变，请重新打开。")
        result.write_text(json.dumps(info, ensure_ascii=False), encoding="utf8")
        return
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
    embedded = embedded_parts(raw)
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

    textures = Textures(source.parent, library, output)
    info["missingTextures"] = textures.missing
    info["viewBasis"] = view_basis(blocks)
    info["records"] = relay["inspect_records"](source)
    # Keep reference order, including suppressed references without meshes.
    tree_rows = info["structure"] = []
    subassemblies = {}
    for candidate in source.parent.iterdir():
        if candidate.suffix.casefold() == ".sldasm" and not candidate.is_symlink() and candidate.is_file():
            subassemblies.setdefault(candidate.name.casefold(), []).append(str(candidate))
    display = DisplayLists(blocks, textures)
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
            saved = display.mesh(key[0], model)
        except (ValueError, RuntimeError, IndexError, OverflowError, struct.error):
            saved = None
        try:
            data = None
            if not saved:
                entry = embedded.get(key[0])
                data = entry.inflate() if entry and entry.expanded <= 256*1024**2 else resolver(name)
                if data:
                    saved = saved_part(data, textures)
            if saved:
                packed, details = saved
            else:
                mesh = None
                if data:
                    try:
                        mesh = load_mesh(name, data)
                    except (UnsupportedFormat, ValueError, RuntimeError, IndexError):
                        pass
                if not mesh:
                    mesh = display.mesh(key[0], model, legacy=True)
                if not mesh or not all(math.isfinite(x) for point in mesh.vertices for x in point):
                    return None
                packed = relay["packed"](mesh)
                details = dict(vertices=len(mesh.vertices), triangles=len(mesh.triangles))
        except (ValueError, RuntimeError, OSError, IndexError, AssemblyError, KeyError, UnsupportedFormat):
            return None
        total += len(packed)
        if total > 512*1024**2:
            raise ValueError("零件网格合计超过 512 MB")
        index = len(cache) - 1
        (output / f"{index}.mesh").write_bytes(packed)
        # Only the resolver may supply an editable local path, never
        # the Windows path or an imported component name in the document.
        if key[0] not in embedded:
            try:
                local = resolver.locate(name)
                if local:
                    details["part"] = str(local)
            except OSError:
                pass  # The independent cached mesh is still usable.
        cache[key] = dict(meshIndex=index, **details)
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
            child = ref.get("swModelRef")
            title = (ref.get("swName") or "零件") + "-" + (ref.get("swReferenceNumber") or "?")
            label = path + "/" + title if path else title
            suppressed = ref.get("swSuppressed") == "YES"
            row = dict(label=label, name=title, depth=len(stack), suppressed=suppressed, assembly=False)
            tree_rows.append(row)
            if suppressed:
                info["suppressed"] += 1
                continue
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
                row["assembly"] = True
                leaf = file.get("swPath", "").replace(chr(92), "/").rsplit("/", 1)[-1].casefold()
                matches = subassemblies.get(leaf, [])
                if len(matches) == 1:
                    row["path"] = matches[0]
                place(child, world, label, visible_off, stack | {model_id})
                continue
            name = (file.get("swPath") or "").replace(chr(92), "/").rsplit("/", 1)[-1]
            part = component(name, models[child]) if name.lower().endswith(".sldprt") else None
            if part:
                row["index"] = len(items)
                items.append(dict(part, label=label, hidden=visible_off, placement=world, component=name.casefold()))
            else:
                skipped(name or label)

    place(active.get("swModelRef"), IDENTITY, "", False, set())
    if display.data:
        info["lights"] = saved_lights(display.data)
    if not items and not image:
        raise ValueError("装配体没有可读的缓存，请指定引用零件目录。")
    if relay["sha"](source.read_bytes()) != info["sourceSHA256"]:
        raise ValueError("读取期间装配文件已改变，请重新打开。")
    from NativeMateGraph import overview
    overview(source, raw, info)
    catalog(source, info, embedded)
    annotate(source, info)
    if embedded:
        import NativeInline
        NativeInline.annotate(embedded,display,info)
    (output / "result.json").write_text(json.dumps(info, ensure_ascii=False), encoding="utf8")


if __name__ == "__main__":
    try:
        inspect(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]) if len(sys.argv) > 4 else None)
    except Exception as exc:
        sys.exit(f"{type(exc).__name__}: {str(exc)[:300]}")
