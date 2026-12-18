"""Interactive macOS regression. Run from Terminal, then focus a loaded Codex thread.

python3 tests/refocus.py .build/dist/plugins/codex-outline
The test never activates another app, jumps, or prints conversation content.
"""
import json
from pathlib import Path
import select
import subprocess
import sys
import time

plugin = Path(sys.argv[1]).resolve()
with subprocess.Popen(["./bin/outline"], cwd=plugin, text=True,
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE) as server:
    def call(method, params):
        request = dict(jsonrpc="2.0", id=1, method=method, params=params)
        print(json.dumps(request), file=server.stdin, flush=True)
        assert select.select([server.stdout], [], [], 5)[0], "Missing MCP response"
        return json.loads(server.stdout.readline())["result"]

    call("initialize", dict(protocolVersion="2025-11-25", capabilities={},
                            clientInfo=dict(name="refocus-test", version="1")))
    print('{"jsonrpc":"2.0","method":"notifications/initialized"}', file=server.stdin, flush=True)
    args = {}
    for attempt in range(60):
        result = call("tools/call", dict(name="read_outline", arguments=args))["_meta"]["outline"]
        if attempt == 0:
            assert result.get("status") == "inactive", "Start with Codex in the background"
            print("Focus a loaded Codex thread within 60 seconds.", flush=True)
        if result["changed"]:
            args["knownRevision"] = result["revision"]
            assert result.get("status") != "permission", "Accessibility permission required"
            if result.get("turn"):
                print("Background start and foreground recovery OK", flush=True)
                break
        time.sleep(1)
    else:
        raise AssertionError("No validated turn after background start")
