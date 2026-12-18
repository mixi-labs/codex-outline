"""Verify a built marketplace and exercise MCP without reading the foreground app."""
import json
from pathlib import Path
import os
import tempfile
import select
import re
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

# Never depend on, or monitor, the developer's Codex settings in these tests.
sandbox = tempfile.TemporaryDirectory()
test_env = dict(os.environ, CODEX_HOME=sandbox.name)
with subprocess.Popen([config["command"]], cwd=plugin, text=True, env=test_env,
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE) as service:
    try:
        def call(method, **params):
            request = dict(jsonrpc="2.0", id=1, method=method, params=params)
            service.stdin.write(json.dumps(request) + "\n")
            service.stdin.flush()
            assert select.select([service.stdout], [], [], 10)[0], method
            return json.loads(service.stdout.readline())["result"]

        info = call("initialize", protocolVersion="2025-11-25", capabilities={},
                    clientInfo=dict(name="outline-tests", version="1"), _meta={"openai/locale":"zh-Hans-CN"})["serverInfo"]
        assert info == {"name": manifest["name"], "version": version}, info
        service.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        tools = call("tools/list")["tools"]
        assert {t["name"] for t in tools} == {"open_outline", "read_outline", "jump_to_heading"}
        uri = next(t for t in tools if t["name"] == "open_outline")["_meta"]["ui"]["resourceUri"]
        assert uri == f"ui://codex-outline/panel-{version}.html"
        panel = call("resources/read", uri=uri)["contents"][0]["text"]
        defaults = re.search(r'<html lang="zh" data-system-language="(en|zh)">', panel)
        assert defaults, "The session locale must be available before UI initialization"
        template = (plugin / "panel.html").read_text()
        assert panel == template.replace('<html lang="en" data-system-language="en">', defaults[0])
        assert tools[0]["title"] == "大纲"
        cases = [
            ({"openai/locale":"EN_gb"}, "Outline"),
            ({"webplus/i18n":"zh-TW"}, "大纲"),
            ({"openai/locale":"fr-FR"}, "Outline" if defaults[1] == "en" else "大纲"),
            ({}, "大纲")
        ]
        for meta, expected in cases:
            localized = call("tools/list", _meta=meta)["tools"]
            assert localized[0]["title"] == expected
            assert [t["name"] for t in localized] == [t["name"] for t in tools]
            assert all(t["description"].isascii() == (expected == "Outline") for t in localized)
            result = call("tools/call", name="open_outline", arguments={}, _meta=meta)["_meta"]
            assert result["language"] == ("en" if expected == "Outline" else "zh")
            assert result["systemLanguage"] == defaults[1]
        assert f"version:'{version}'" in panel
        service.stdin.close()
        assert service.wait(timeout=5) == 0
    finally:
        if service.poll() is None:
            service.kill()
# Override AppleLanguages for each child process only. Exercise the real
# Foundation preference path without reading the active Codex conversation.
for preferences, host, expected in [
    (["zh-Hans-CN"], None, "zh"),
    (["en-US"], "zh-HK", "zh"),
    (["zh-Hans-CN"], "en-GB", "en"),
    (["ja-JP", "zh-CN"], "fr-CA", "zh"),
    (["ja-JP"], None, "en"),
]:
    languages = "(" + ",".join(json.dumps(tag) for tag in preferences) + ")"
    params = dict(protocolVersion="2025-11-25", capabilities={}, clientInfo=dict(name="test",version="1"))
    if host:
        params["_meta"] = {"openai/locale":host}
    requests = [
        dict(id=1, jsonrpc="2.0", method="initialize", params=params),
        dict(jsonrpc="2.0", method="notifications/initialized"),
        dict(id=2, jsonrpc="2.0", method="tools/list"),
    ]
    run = subprocess.run([config["command"], "-AppleLanguages", languages], cwd=plugin, text=True, env=test_env,
                         input="".join(json.dumps(item) + "\n" for item in requests),
                         stdout=subprocess.PIPE, timeout=10, check=True)
    tools = json.loads(run.stdout.splitlines()[-1])["result"]["tools"]
    title = next(t["title"] for t in tools if t["name"] == "open_outline")
    assert title == {"en":"Outline","zh":"大纲"}[expected], (preferences, host, title)

# A single long-lived MCP process must handle both in-place saves and the
# atomic file replacements used by desktop settings. Simulate a Chinese Mac.
prefs = Path(sandbox.name) / "config.toml"
prefs.write_text('[desktop]\nlocaleOverride = "en-US"\n')
with subprocess.Popen([config["command"], "-AppleLanguages", '("zh-Hans-CN")'],
                      cwd=plugin, text=True, env=test_env,
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE) as service:
    try:
        def expect_change(title):
            assert select.select([service.stdout], [], [], 5)[0], "Missing list_changed"
            assert json.loads(service.stdout.readline()) == {
                "jsonrpc":"2.0", "method":"notifications/tools/list_changed"}
            assert call("tools/list")["tools"][0]["title"] == title

        init = call("initialize", protocolVersion="2025-11-25", capabilities={},
                    clientInfo=dict(name="outline-tests", version="1"))
        assert init["capabilities"]["tools"]["listChanged"]
        service.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        assert call("tools/list")["tools"][0]["title"] == "Outline"
        prefs.write_text('[desktop]\nlocaleOverride = "zh-CN"\n')
        expect_change("大纲")
        replacement = prefs.with_suffix(".tmp")
        replacement.write_text('[desktop]  # ui\n localeOverride = "en" # English\n')
        replacement.replace(prefs)
        expect_change("Outline")
        prefs.write_text('[desktop]\nlocaleOverride = "en-GB"\n')
        assert not select.select([service.stdout], [], [], 0.4)[0], "Redundant notification"
        prefs.write_text('[other]\nlocaleOverride = "en"\n[desktop]\nlocaleOverride = "fr"\n')
        expect_change("大纲")
        assert call("tools/list", _meta={"openai/locale":"en"})["tools"][0]["title"] == "Outline"
        service.stdin.close()
        assert service.wait(timeout=5) == 0
    finally:
        if service.poll() is None:
            service.kill()
sandbox.cleanup()
print(f"Universal binary, code signature, MCP and panel {version} OK")
