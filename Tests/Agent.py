"""Run the signed AXIS_TEST app with a disposable GUI document and real stdio clients."""
import json
from concurrent.futures import ThreadPoolExecutor
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

exe = Path(sys.argv[1] if len(sys.argv) > 1 else ".build/AxisCAD.app").resolve() / "Contents/MacOS/AxisCAD"
root = Path(tempfile.mkdtemp(prefix="AxisCAD-Agent-"))
print("Agent test output", root, flush=True)


def wait_for(name):
    path = root / name
    for _ in range(1200):
        if path.exists():
            path.unlink()
            return
        if app.poll() is not None:
            raise AssertionError(f"GUI exited {app.returncode} before {name}")
        time.sleep(.1)
    raise TimeoutError(name)


def control(action):
    path = root / "control"
    temp = root / "tmp"
    temp.write_text(action)
    temp.replace(path)
    wait_for(action + ".done")


def cli(*args, error=False, stdin=None):
    result = subprocess.run([exe, "--cli", *args], capture_output=True, text=True, timeout=150, input=stdin)
    if error:
        assert result.returncode == 1 and "error" in json.loads(result.stderr), result
        return result.stderr
    assert result.returncode == 0, result
    if stdin is not None:
        return [json.loads(line) for line in result.stdout.splitlines()]
    return json.loads(result.stdout)


def send(value):
    mcp.stdin.write(json.dumps(value) + "\n")
    mcp.stdin.flush()


def rpc(method, params=None):
    send(dict(jsonrpc="2.0", id=method, method=method, params=params or {}))
    line = mcp.stdout.readline()
    assert line, (method, mcp.poll())
    response = json.loads(line)
    assert response["id"] == method, response
    return response


def call(tool, error=False, **args):
    response = rpc("tools/call", dict(name=tool, arguments=args))
    result = response["result"]
    assert result["isError"] == error, result
    if error:
        return result["content"][0]["text"]
    assert json.loads(result["content"][0]["text"]) == result["structuredContent"]
    return result["structuredContent"]


def close_enough(a, b):
    assert math.isclose(a, b, abs_tol=1e-4), (a, b)


def check():
    global mcp
    assert cli("config")["mcpServers"]["axiscad"]["command"] == str(exe)
    tools = cli("tools")["tools"]
    assert {t["name"] for t in tools} == set("inspect sketch extrude revolve hole fillet chamfer pattern move combine edit measure undo redo export".split())
    mcp = subprocess.Popen([exe, "--mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    version_key = "io.modelcontextprotocol/protocolVersion"
    meta = {version_key: "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {}}
    assert rpc("server/discover", {"_meta": {version_key: "unknown"}})["error"]["code"] == -32022
    assert rpc("tools/list", {"_meta": {version_key: "2026-07-28"}})["error"]["code"] == -32602
    assert rpc("server/discover", {"_meta": meta})["result"]["resultType"] == "complete"
    assert rpc("tools/list", {"_meta": meta})["result"]["tools"] == tools
    assert rpc("tools/call", {"_meta": meta, "name": "inspect"})["result"]["structuredContent"]["featureCount"] == 0
    mcp.stdin.close()
    assert mcp.wait(timeout=15) == 0
    mcp = subprocess.Popen([exe, "--mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    response = rpc("initialize", dict(protocolVersion="2025-11-25", clientInfo=dict(name="test", version="1"), capabilities={}))
    assert response["result"]["protocolVersion"] == "2025-11-25"
    send(dict(jsonrpc="2.0", method="notifications/initialized"))
    send(dict(jsonrpc="2.0", method="tools/call", params=dict(name="sketch", arguments={"profile": "circle", "diameter": 8})))
    assert rpc("tools/list")["result"]["tools"] == tools
    assert rpc("tools/call", {"name": "shell"})["error"]["code"] == -32602
    assert rpc("ping")["result"] == {}
    initial = call("inspect")
    assert initial["features"] == [] and initial["bodies"] == []
    print("PASS MCP discovery, initialize, notifications and CLI schema parity", flush=True)

    control("pause")
    cli("inspect", error=True)
    call("inspect", error=True)
    control("resume")
    control("draft")
    call("sketch", profile="rectangle", width=20, height=30, error=True)
    control("cancel")
    first = call("sketch", profile="rectangle", width=80, height=50, revision=initial["revision"])
    assert first["featureCount"] == 1 and not first["bodies"]
    assert "inspect" in call("extrude", depth=8, revision=initial["revision"], error=True)
    pad = cli("extrude", "--depth", "8", "--sketch", first["feature"], "--revision", first["revision"])
    assert pad["featureCount"] == 2 and len(pad["bodies"]) == 1
    assert pad["feature"] == pad["bodies"][0]["id"]
    close_enough(call("measure")["volume"], 32000)
    if os.environ.get("AXIS_TEST_NATIVE_2025") == "1":
        native = call("export", name="local-solid")
        path = Path(native["path"])
        assert path == root / "exports/local-solid.SLDPRT"
        assert native["conversionPending"] is False and native["format"]=="sldprt"
        assert path.read_bytes()[4:8] == bytes([0,0,0,4])
        assert "已存在" in call("export", name="local-solid", error=True)
        print("PASS local 2025 native part via MCP without a writer host", flush=True)
    state = call("inspect")
    assert state["features"][1]["sketch"] == first["feature"]
    call("hole", diameter=5, x=500, error=True)
    control("failure")
    for bad in ({"diameter": True}, {"diameter": 0}, {"diameter": 5, "z0": 2}, {"diameter": 5, "target": "missing"}):
        call("hole", error=True, **bad)
    call("sketch", profile="polyline", points=[[1,2],[2,3],[True,1]], error=True)
    assert call("inspect")["revision"] == state["revision"]
    close_enough(call("measure")["volume"], 32000)
    print("PASS paused access, draft, stale revision, invalid arguments, geometry rollback", flush=True)

    call("chamfer", radius=1)
    close_enough(call("measure")["volume"], 32000-4*0.5*8)
    call("undo")
    cli("fillet", '{"radius":5}')
    hole = call("hole", diameter=5, x=-30, y=15)
    call("pattern", source=hole["feature"], mode="linear", count=3, dx=30)
    call("sketch", profile="circle", diameter=24, z=8)
    call("extrude", depth=6, operation="join")
    call("hole", diameter=12)
    time.sleep(.45)
    control("capture")
    control("compact")
    time.sleep(.45)
    control("narrow")
    control("wide")
    vol = call("measure")["volume"]
    close_enough(vol, (80*50 - (4-math.pi)*25 - 3*math.pi*2.5**2)*8 + math.pi*(12**2*6-6**2*14))
    call("edit", feature=first["feature"], dimension="w", value=90)
    close_enough(call("measure")["volume"], vol+4000)
    call("undo")
    close_enough(call("measure")["volume"], vol)
    call("redo")
    close_enough(call("measure")["volume"], vol+4000)
    assert "SLDPRT" in call("export", name="native", error=True)
    assert not (root / "exports/native.SLDPRT").exists()
    bundle = call("export", name="native", format="package")
    assert bundle["conversionPending"] and (Path(bundle["path"]) / "AxisConvert.txt").read_text().startswith("AXIS-OFFLINE 1 PART")
    for fmt in ("axis", "step", "stl", "brep", "iges"):
        saved = call("export", format=fmt, name="mount")
        path = Path(saved["path"])
        assert path == root / "exports" / ("mount." + fmt) and path.stat().st_size == saved["bytes"] > 100
        if fmt == "axis":
            assert json.loads(path.read_text())["features"][0]["p"]["w"] == 90
        if fmt == "step":
            assert path.read_bytes().startswith(b"ISO-10303-21")
        call("export", format=fmt, name="mount", error=True)
    call("export", format="axis", name="../outside", error=True)
    assert not (root / "outside.axis").exists()
    print("PASS feature history, linked edits, exact volume, undo/redo, five exports, no overwrite", flush=True)

    batch = cli("run", stdin='{"tool":"sketch","arguments":{"profile":"circle","diameter":6,"x":60}}\n'
                              '{"tool":"extrude","arguments":{"depth":8}}\n')
    assert len(batch) == 2 and batch[1]["step"] == batch[0]["step"]+1
    call("move", x=-20, target=batch[1]["feature"])
    call("combine", target=pad["feature"], other=batch[1]["feature"], operation="union")
    tri = call("sketch", profile="polyline", points=[[1,1],[3,1],[3,5]], plane="xz", x=80)
    rotated = call("revolve", sketch=tri["feature"], pivot=0, angle=180)
    assert len(rotated["bodies"]) == 2
    control("manual")
    call("undo", error=True)
    assert len(call("inspect")["bodies"]) == 1
    control("replace")
    call("inspect", error=True)
    print("PASS streamed CLI, move, combine, revolve, manual history boundary and document reset", flush=True)

    control("resume")
    revision = call("inspect")["revision"]
    def draw(diameter):
        return subprocess.run([exe, "--cli", "sketch", "--profile", "circle", "--diameter", str(diameter),
                               "--revision", revision], capture_output=True, text=True, timeout=150)
    with ThreadPoolExecutor(max_workers=2) as clients:
        results = list(clients.map(draw, (10, 20)))
    assert sorted(p.returncode for p in results) == [0, 1], results
    assert call("inspect")["featureCount"] == 1
    control("replace")
    control("resume")
    control("example")
    control("pause")
    control("resume")
    time.sleep(1)
    assert call("inspect")["featureCount"] == 1
    control("replace")
    control("resume")
    control("example")
    control("exampleResult")
    measured = call("measure")["volume"]
    close_enough(measured, (80*50-(4-math.pi)*25-4*math.pi*2.5**2)*8 + math.pi*(12**2*6-6**2*14))
    print("PASS concurrent revision check, interrupted and complete ten-step example", flush=True)


app = subprocess.Popen([exe], env=dict(os.environ, AXIS_SMOKE=str(root), AXIS_AGENT_TEST=str(root), AXIS_BUILTIN_ICONS="1"))
mcp = None
try:
    wait_for("ready")
    control("wide")
    check()
    if len(sys.argv) > 2:
        for name in ("capture", "failure", "narrow", "example"):
            shutil.copyfile(root / (name + ".png"), Path(sys.argv[2]) / (name + ".png"))
finally:
    if mcp and mcp.poll() is None:
        mcp.stdin.close()
        mcp.wait(timeout=15)
    if app.poll() is None:
        (root / "control").write_text("exit")
        try:
            app.wait(timeout=10)
        except subprocess.TimeoutExpired:
            app.terminate()
            app.wait(timeout=10)
    assert app.returncode == 0, app.returncode
