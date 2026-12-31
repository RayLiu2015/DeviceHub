"""Use only a fake inventory and temporary preferences. No user sessions or device writes."""
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "CLI"))
sys.path.insert(0, str(ROOT / "Tests"))
import qiju_mcp
import hub
from test_hub import MockMi


def req(method, params=None, ident=1):
    msg = {"jsonrpc": "2.0", "method": method}
    if ident is not None:
        msg["id"] = ident
    if params is not None:
        msg["params"] = params
    return msg


def init(version="2025-11-25"):
    return req("initialize", {"protocolVersion": version, "clientInfo": {"name": "test", "version": "1"}, "capabilities": {}})


def call(name, args, ident=2):
    return req("tools/call", {"name": name, "arguments": args}, ident)


class MijiaMCPTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.mi = MockMi()
        self.id = self.mi.inventory[0]["did"]
        self.other = self.mi.inventory[1]["did"]
        for entry in [patch.object(hub, "PREFS", Path(tmp.name) / "prefs"),
                      patch.object(hub, "NativeSession", return_value=self.mi)]:
            entry.start()
            self.addCleanup(entry.stop)
        self.server = qiju_mcp.Server(hub)
        self.server.handle(init())
        self.server.handle(req("notifications/initialized", ident=None))

    def tool(self, name, **args):
        answer = self.server.handle(call(name, args))
        result = answer["result"]
        self.assertFalse(result["isError"])
        data = result["structuredContent"]
        self.assertEqual(data, json.loads(result["content"][0]["text"]))
        return data

    def test_versions_and_handshake(self):
        for version in qiju_mcp.VERSIONS + ("2099-01-01",):
            server = qiju_mcp.Server(hub)
            self.assertEqual(server.handle(req("tools/list"))["error"]["code"], -32002)
            handshake = server.handle(init(version))["result"]
            self.assertEqual(handshake["protocolVersion"],version if version in qiju_mcp.VERSIONS else qiju_mcp.VERSIONS[0])
            self.assertEqual(handshake["serverInfo"]["name"], "qiju-mijia")
            self.assertIsNone(server.handle(req("notifications/initialized", ident=None)))
            data = server.handle(call("list_devices", {}))["result"]
            self.assertEqual("structuredContent" in data, handshake["protocolVersion"] in qiju_mcp.VERSIONS[:2])
            self.assertFalse(data["isError"])

    def test_scope_and_annotations(self):
        result = self.server.handle(req("tools/list"))["result"]
        names = {t["name"]: t["annotations"]["readOnlyHint"] for t in result["tools"]}
        self.assertEqual(names, {"account_status":True,"list_devices":True,"list_homes":True,
                                 "get_device_state":True,"set_property":False,"set_alias":False,"set_favorite":False})
        for name in ("run_action","set_permission","vehicle_location","car","set_house_device","login","shell"):
            self.assertEqual(self.server.handle(call(name, {}))["error"]["code"], -32602)
        self.assertFalse(self.mi.calls)

    def test_account_uses_qiju_session_even_when_signed_out(self):
        for account in ({"connected": False}, {"connected": True, "allowedCount": 1,
                                                "homeCount": 2, "deviceCount": 2}):
            with patch.object(self.mi, "call_tool", return_value=account) as request:
                self.assertEqual(self.tool("account_status"), account)
                request.assert_awaited_once_with("account", {})

    def test_inventory_metadata_and_privacy(self):
        all_items = self.tool("list_devices", include_hidden=True)
        self.assertEqual(len(all_items["devices"]), 2)
        self.assertEqual(self.tool("list_devices", online=True)["online"], 1)
        self.assertEqual(self.tool("list_devices", home="旧居", include_hidden=True)["devices"][0]["id"],self.other)
        self.assertEqual(self.tool("list_devices", room="客厅")["devices"],[])
        homes = self.tool("list_homes")
        self.assertEqual(len(homes["homes"]), 2)
        self.assertEqual(homes["deviceCount"], 2)
        self.assertEqual(homes["online"], 1)
        self.assertNotIn("devices", homes)
        state = self.tool("get_device_state", device=self.id)
        fields = json.dumps([all_items,homes,state])
        for key in ("secret","token","never show",'"did"'):
            self.assertNotIn(key,fields)

    def test_refresh_marks_stale_instead_of_success(self):
        self.mi.fail_refresh = True
        result = self.tool("list_devices", refresh=True)
        self.assertEqual(result["listSource"], "local")
        self.assertEqual(result["savedTime"], 120)
        self.assertIn("426",result["warning"])
        self.assertNotIn("private",result["warning"])

    def test_names_and_local_preferences(self):
        ambiguous = self.server.handle(call("get_device_state", {"device":"卧室灯"}))
        self.assertTrue(ambiguous["result"]["isError"])
        self.tool("set_favorite",device=self.id,enabled=True)
        self.tool("set_alias",device=self.id,alias="靠窗")
        device = self.tool("list_devices",favorites=True)["devices"][0]
        self.assertEqual((device["name"],device["id"]),("靠窗",self.id))
        self.tool("set_alias",device="靠窗",alias="")
        self.assertEqual(self.tool("list_devices")["devices"][0]["name"],"卧室灯")
        self.tool("set_favorite",device=self.id,enabled=False)
        self.assertFalse(self.tool("list_devices",favorites=True)["devices"])
        self.assertFalse(self.mi.writes)

    def test_default_preview_and_confirmed_apply(self):
        payload = {"device":self.id,"property":"light.on","value":True}
        preview = self.tool("set_property",**payload)
        self.assertFalse(preview["applied"])
        self.assertEqual(preview["property"]["current"],0)
        for bad in ({"apply":True},{"apply":True,"expect":1},{"apply":True,"expect":0,"device":"卧室灯"},
                    {"apply":True,"expect":0,"property":"lock.unlock"}):
            self.assertTrue(self.server.handle(call("set_property",{**payload,**bad}))["result"]["isError"])
        self.assertFalse(self.mi.writes)
        verified = self.tool("set_property",**payload,apply=True,expect=0)
        self.assertTrue(verified["applied"])
        self.assertEqual(len(self.mi.writes),1)
        self.assertTrue(self.mi.writes[0]["confirmed"])

    def test_stale_replay_and_unchanged_target_do_not_send(self):
        args = {"device": self.id, "property": "light.brightness", "value": 65,
                "apply": True, "expect": 40}
        self.assertTrue(self.tool("set_property", **args)["applied"])
        self.assertTrue(self.server.handle(call("set_property", args))["result"]["isError"])
        result = self.tool("set_property", **{**args, "expect": 65})
        self.assertTrue(result["unchanged"])
        self.assertFalse(result["applied"])
        self.assertEqual(len(self.mi.writes), 1)

    def test_denied_and_uncertain(self):
        args={"device":self.id,"property":"light.brightness","value":65,"apply":True,"expect":40}
        self.mi.inventory[0]["agent_writable"]=False
        self.assertTrue(self.server.handle(call("set_property",args))["result"]["isError"])
        self.assertFalse(self.mi.writes)
        self.mi.inventory[0]["agent_writable"]=True
        self.mi.confirm=False
        self.assertTrue(self.server.handle(call("set_property",args))["result"]["isError"])
        self.assertEqual(len(self.mi.writes),1)

    def test_strict_arguments_and_notifications(self):
        base={"device":self.id,"property":"light.on","value":True,"apply":True,"expect":0}
        for changes in [{"apply":1},{"apply":"true"},{"value":1.0},{"value":{}},{"value":-1},
                        {"expect":False},{"raw":True},{"device":"abc\n--apply"},{"value":"on;exit"}]:
            self.assertEqual(self.server.handle(call("set_property",{**base,**changes}))["error"]["code"],-32602)
        self.assertIsNone(self.server.handle(call("set_property", base, None)))
        self.assertFalse(self.mi.calls)

    def test_frames_and_error_redaction(self):
        messages = [init(),req("notifications/initialized",ident=None),req("ping",ident="ping"),call("list_devices",{})]
        stream = b"invalid-json\n" + b" " * (qiju_mcp.MAX_FRAME+2) + b"\n"
        stream += b"".join((json.dumps(x)+"\n").encode() for x in messages)
        target = io.BytesIO()
        qiju_mcp.serve(hub,io.BytesIO(stream),target)
        replies = list(map(json.loads,target.getvalue().splitlines()))
        self.assertEqual(len(replies),5)
        self.assertEqual(replies[0]["error"]["code"],-32700)
        self.assertEqual(replies[1]["error"]["code"],-32600)
        self.assertEqual(replies[-1]["result"]["structuredContent"]["online"],1)
        with patch.object(hub,"run",side_effect=OSError("private information")):
            reply=self.server.handle(call("list_devices",{}))
            self.assertTrue(reply["result"]["isError"])
            self.assertNotIn("private information",json.dumps(reply))

    def test_entrypoint_stdio(self):
        requests = [init(), req("notifications/initialized", ident=None), req("tools/list",ident=10)]
        p = subprocess.run([str(ROOT/"CLI/qiju"),"mcp"],
                           input=b"".join((json.dumps(x)+"\n").encode() for x in requests),
                           capture_output=True, timeout=5)
        self.assertEqual(p.returncode,0)
        self.assertFalse(p.stderr)
        hello, tools = map(json.loads,p.stdout.splitlines())
        self.assertEqual(hello["result"]["serverInfo"]["version"],hub.VERSION)
        self.assertEqual(len(tools["result"]["tools"]),7)


if __name__ == "__main__":
    unittest.main()
