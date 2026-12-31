"""Verify the installed stdio service. --codex also checks registration and cached data."""
import argparse
import json
from pathlib import Path
import subprocess


def call(index, name, **arguments):
    return {"jsonrpc": "2.0", "id": index, "method": "tools/call",
            "params": {"name": name, "arguments": arguments}}


def read_json(*command):
    result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True,
                            timeout=10, check=True)
    return json.loads(result.stdout)


def check(cli, codex=False):
    command = [str(cli), "mcp"]
    messages = [
        dict(jsonrpc="2.0", id=1, method="initialize", params=dict(
            protocolVersion="2025-11-25", clientInfo=dict(name="qiju-check", version="1.0"), capabilities={})),
        dict(jsonrpc="2.0", method="notifications/initialized"),
        dict(jsonrpc="2.0", id=2, method="tools/list"),
    ]
    if codex:
        config = read_json("codex", "mcp", "get", "qiju-mijia", "--json")
        transport = config["transport"]
        # Never launch an arbitrary command from the registration.
        if (config["enabled"] is not True or transport["type"] != "stdio"
                or transport["command"] != str(Path.home() / ".local/bin/qiju")
                or [transport["command"], *transport["args"]] != command):
            raise SystemExit("Codex 的 qiju-mijia 未指向栖居，已停止核验。")
        account = read_json(str(cli), "account", "--json")
        messages.append(call(3, "account_status"))
        if account["connected"]:
            messages.append(call(4, "list_devices", include_hidden=True, refresh=False))

    data = b"".join((json.dumps(m) + "\n").encode() for m in messages)
    out = subprocess.run(command, input=data, capture_output=True, timeout=15, check=True)
    replies = [json.loads(row) for row in out.stdout.splitlines()]
    by_id = {row["id"]: row["result"] for row in replies}
    assert len(replies) == len(by_id) == len(messages) - 1
    info = by_id[1]["serverInfo"]
    tools = {t["name"]: t for t in by_id[2]["tools"]}
    assert info["name"] == "qiju-mijia"
    version = subprocess.check_output([str(cli), "--version"], text=True, timeout=5).strip().split()[-1]
    assert info["version"] == version
    assert set(tools) == {"account_status", "list_homes", "list_devices", "get_device_state",
                          "set_property", "set_favorite", "set_alias"}
    assert tools["set_property"]["inputSchema"]["properties"]["apply"]["default"] is False
    assert tools["get_device_state"]["annotations"]["readOnlyHint"] is True
    print("栖居米家 MCP 握手及工具清单核验通过")
    if codex:
        assert not by_id[3]["isError"] and by_id[3]["structuredContent"] == account
        if not account["connected"]:
            print("Codex 已配置栖居，米家当前未登录，未核对设备。")
            return
        assert not by_id[4]["isError"]
        inventory = by_id[4]["structuredContent"]
        assert inventory["listSource"] == "local" and not inventory["warning"]
        assert inventory["savedTime"] == account["savedTime"]
        assert len(inventory["devices"]) == account["deviceCount"]
        assert sum(item["permitted"] for item in inventory["devices"]) == account["allowedCount"]
        print("Codex 注册、米家本机会话、设备数及授权数核验通过")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("--codex", action="store_true")
    args = parser.parse_args()
    check(args.cli, args.codex)
