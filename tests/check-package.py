"""Verify a built marketplace and exercise MCP without reading the foreground app."""
import json
from pathlib import Path
import select
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
market = json.loads((root / ".agents/plugins/marketplace.json").read_text())
assert market["name"] == "mixi-labs"
entry, = market["plugins"]
assert entry["source"] == {"source": "local", "path": "./plugins/codex-outline"}
plugin = root / entry["source"]["path"]
manifest = json.loads((plugin / ".codex-plugin/plugin.json").read_text())
assert entry["name"] == manifest["name"] == "codex-outline"
version = manifest["version"]
config = json.loads((plugin / manifest["mcpServers"]).read_text())["mcpServers"]["outline"]
assert config == {"command": "./bin/outline", "args": [], "cwd": "."}
binary = plugin / config["command"]
subprocess.run(["xcrun", "lipo", str(binary), "-verify_arch", "arm64", "x86_64"], check=True)
subprocess.run(["codesign", "--verify", "--strict", "--all-architectures", str(binary)], check=True)

with subprocess.Popen([config["command"]], cwd=plugin, text=True,
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE) as service:
    try:
        def call(method, **params):
            request = dict(jsonrpc="2.0", id=1, method=method, params=params)
            service.stdin.write(json.dumps(request) + "\n")
            service.stdin.flush()
            assert select.select([service.stdout], [], [], 10)[0], method
            return json.loads(service.stdout.readline())["result"]

        info = call("initialize", protocolVersion="2025-11-25", capabilities={},
                    clientInfo=dict(name="outline-tests", version="1"))["serverInfo"]
        assert info == {"name": manifest["name"], "version": version}, info
        service.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        tools = call("tools/list")["tools"]
        assert {t["name"] for t in tools} == {"open_outline", "read_outline", "jump_to_heading"}
        uri = next(t for t in tools if t["name"] == "open_outline")["_meta"]["ui"]["resourceUri"]
        assert uri == f"ui://codex-outline/panel-{version}.html"
        panel = call("resources/read", uri=uri)["contents"][0]["text"]
        assert panel == (plugin / "panel.html").read_text()
        assert f"version:'{version}'" in panel
        service.stdin.close()
        assert service.wait(timeout=5) == 0
    finally:
        if service.poll() is None:
            service.kill()
print(f"Universal binary, code signature, MCP and panel {version} OK")
