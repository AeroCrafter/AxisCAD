"""Compile one main revision and replace the single workspace AxisCAD.app.

Run from the shared Mac checkout. Use --check to build and test without
installing. The existing versioned workspace bundle is migrated once.
"""

import argparse
import ctypes
import fcntl
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import zipfile
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOME = ROOT.parent
CACHE = HOME / ".work" / "axis-install"
IDENTITY = "studio.aerocrafter.AxisCAD"
NAME = "AxisCAD.app"
LEGACY = "AxisCAD 0.7.0.app"


def require(test, reason):
    if not test:
        raise RuntimeError(reason)


def run(*args, **kwargs):
    return subprocess.run(args, cwd=ROOT, check=True, **kwargs)


def git(*args):
    return run("git", *args, stdout=subprocess.PIPE, text=True).stdout.strip()


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for data in iter(lambda: stream.read(1024**2), b""):
            h.update(data)
    return h.hexdigest()


def manifest(app):
    with (app / "Contents" / "Info.plist").open("rb") as data:
        values = plistlib.load(data)
    require(
        values.get("CFBundleIdentifier") == IDENTITY
        and values.get("CFBundleExecutable") == "AxisCAD"
        and not values.get("LSUIElement"),
        "目标不是 AxisCAD 正式应用。",
    )
    return values


def current(home):
    paths = [p for p in (home / NAME, home / LEGACY) if os.path.lexists(p)]
    require(len(paths) <= 1, "发现两个独立程序，请先核对现有内容。")
    if paths:
        app = paths[0]
        require(app.is_dir() and not app.is_symlink(), "现有应用路径不安全。")
        manifest(app)
        return app
    return None


def inspect(app, tip):
    require(manifest(app).get("AxisCADRevision") == tip, "应用不属于当前主线。")
    run("codesign", "--verify", "--deep", "--strict", app)
    exe = app / "Contents" / "MacOS" / "AxisCAD"
    result = run(exe, "--cli", "tools", stdout=subprocess.PIPE, timeout=45)
    require(json.loads(result.stdout)["tools"], "CLI 工具清单为空。")
    return digest(exe)


def exchange(a, b):
    # No intermediate half-written bundle, even during an in-place upgrade.
    lib = ctypes.CDLL(None, use_errno=True)
    if lib.renamex_np(os.fsencode(a), os.fsencode(b), 2):
        raise OSError(ctypes.get_errno(), "无法原位更新 AxisCAD。")


def rename_new(a, b):
    lib = ctypes.CDLL(None, use_errno=True)
    if lib.renamex_np(os.fsencode(a), os.fsencode(b), 4):
        raise OSError(ctypes.get_errno(), "目标已存在或无法移动。")


@contextmanager
def lock():
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "lock").open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


def snapshot(tip, work):
    src = work / "source"
    src.mkdir()
    package = work / "AxisCAD-source.zip"
    run("git", "archive", "--format=zip", "--prefix=AxisCAD/", "-o", package, tip)
    # Preserve executable bits from the Git tree while unpacking.
    tree = work / "source.tar"
    run("git", "archive", "-o", tree, tip)
    run("tar", "-xf", tree, "-C", src)
    build = work / "build"
    build.mkdir()
    cache = ROOT / ".build"
    if (cache / "headers/BRepPrimAPI_MakeBox.hxx").is_file():
        (build / "headers").symlink_to(cache / "headers")
        for name in ["LICENSE_LGPL_21.txt", "OCCT_LGPL_EXCEPTION.txt", "AxisCAD.icns"]:
            if (cache / name).is_file():
                shutil.copy2(cache / name, build / name)
    run("bash", src / "build.sh", env=dict(os.environ, AXIS_BUILD=str(build), AXIS_LOCAL_REVISION=tip))
    app = build / NAME
    before = inspect(app, tip)
    binary = work / "AxisCAD-AppleSilicon.zip"
    run("ditto", "-c", "-k", "--norsrc", "--keepParent", app, binary)
    for archive in (binary, package):
        with zipfile.ZipFile(archive) as zipped:
            require(zipped.testzip() is None, "压缩包校验失败。")
            require(
                not any(
                    p.lower().endswith((".sldasm", ".sldprt", ".exe", ".dll", ".msi"))
                    for p in zipped.namelist()
                ),
                "发布包包含本机模型或厂商文件。",
            )
    run("ditto", "-x", "-k", binary, work / "verify")
    require(inspect(work / "verify" / NAME, tip) == before, "打包的程序与构建不一致。")
    return app, binary, package, before


def activate(tip, app, binary, source, expected, previous):
    require(git("rev-parse", "main") == tip, "构建时主线已更新，保留现有应用，请重新集成。")
    require(current(HOME) == previous, "构建过程中已有其他安装操作。")
    if previous and (previous / "Contents/Helpers/AxisFeatureReader").is_file():
        require((app / "Contents/Helpers/AxisFeatureReader").is_file(), "缺少现有的原生特征读取器。")
    target = HOME / NAME
    release = HOME / "发布包"
    release.mkdir(exist_ok=True)
    # Keep a compressed rollback in the hidden work area. Do not leave
    # competing runnable copies behind, even for a migration.
    backup = Path(tempfile.mkdtemp(prefix="before-" + tip[:8] + "-", dir=CACHE))
    if previous:
        run("ditto", "-c", "-k", "--norsrc", "--keepParent", previous, backup / "previous.zip")
        with zipfile.ZipFile(backup / "previous.zip") as z:
            require(z.testzip() is None, "旧程序备份校验失败。")
    retired = [
        p
        for p in release.iterdir()
        if p.is_file()
        and not p.is_symlink()
        and re.fullmatch(r"AxisCAD-(?:0\.7\.0-)?(?:AppleSilicon|source(?:-[0-9a-f]+)?)\.zip", p.name)
    ]
    swapped = renamed = created = False
    moved = []
    deployed = []
    try:
        for old in retired:
            rename_new(old, backup / old.name)
            moved.append(old)
        for bundle in (binary, source):
            rename_new(bundle, release / bundle.name)
            deployed.append(bundle)
        if previous:
            exchange(app, previous)
            swapped = True
            if previous != target:
                rename_new(previous, target)
                renamed = True
        else:
            rename_new(app, target)
            created = True
        require(inspect(target, tip) == expected and current(HOME) == target, "安装后验证失败。")
        require(git("rev-parse", "main") == tip, "安装时主线已有新提交，将保留原程序。")
        hashes = {
            str(p.relative_to(HOME)): digest(p)
            for p in (target / "Contents/MacOS/AxisCAD", release / binary.name, release / source.name)
        }
        data = dict(revision=tip, files=hashes, previous=backup.name)
        record = CACHE / "latest.json"
        latest = record.with_suffix(".new")
        latest.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
        latest.replace(record)
    except BaseException:
        if created:
            rename_new(target, app)
        if renamed:
            rename_new(target, previous)
        if swapped:
            exchange(app, previous)
        for bundle in deployed:
            rename_new(release / bundle.name, bundle)
        for old in moved:
            rename_new(backup / old.name, old)
        raise
    print(f"Updated {target} ({tip[:8]})")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    require(git("rev-parse", "--show-toplevel") == str(ROOT), "请在实际主仓库中运行。")
    require(git("branch", "--show-current") == "main", "仅从 main 集成。")
    with lock(), tempfile.TemporaryDirectory(dir=CACHE, prefix="building-") as tmp:
        tip = git("rev-parse", "main")
        previous = current(HOME)
        built = snapshot(tip, Path(tmp))
        if not args.check:
            activate(tip, *built, previous)
            # The atomic swap changes the bundle inode. Refresh this path
            # without changing other applications' default file associations.
            register = Path("/System/Library/Frameworks/CoreServices.framework/Frameworks/"
                            "LaunchServices.framework/Support/lsregister")
            if register.is_file():
                run(register, "-f", HOME / NAME)


if __name__ == "__main__":
    main()
