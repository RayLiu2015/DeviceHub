"""All device and vehicle responses here are synthetic. No network or Keychain access."""
import asyncio
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "CLI"))
import hub


class MockMi:
    def __init__(self):
        self.inventory = [dict(did=hub.short_id("mi","local-secret-123"), name="卧室灯", category="light", home="公寓",room="卧室",
                               online=True, hidden=False,agent_writable=True,token="very secret"),
                          dict(did=hub.short_id("mi","local-secret-456"), name="卧室灯", category="light", home="旧居",room="卧室",
                               online=False,hidden=True,agent_writable=False)]
        self.device = dict(self.inventory[0], properties=[
            dict(key="2.1",name="light.on", value=False,format="bool",writable=True),
            dict(key="2.2",name="light.brightness", value=40,format="uint8",writable=True,range=[10,100,5],unit="percentage"),
            dict(key="5.2",name="lock.unlock", value=False, format="bool",writable=True),
            dict(key="7.1",name="wifi.password", value="never show",format="string",writable=False)])
        self.writes = []
        self.confirm = True
        self.fail_refresh = False
        self.fail_write = False
        self.calls = []

    async def call_tool(self, tool, args):
        self.calls.append((tool,args))
        if tool == "list_devices":
            if args.get("refresh") and self.fail_refresh:
                raise hub.Problem("HTTP 426 private content")
            data = {"devices":self.inventory,"savedTime":120,"region":"cn"}
        elif tool == "get_device_state":
            data = self.device
        elif tool == "set_property":
            self.writes.append(args)
            if self.fail_write:
                raise OSError("simulated timeout")
            if self.confirm:
                for p in self.device["properties"]:
                    if p["key"] == args["property"]:
                        p["value"] = args["value"]
            data = {"verified":self.confirm}
        else:
            raise AssertionError(tool)
        return data


class HubTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        prefs = patch.object(hub,"PREFS",Path(self.tmp.name)/"prefs")
        prefs.start()
        self.addCleanup(prefs.stop)
        self.mi = MockMi()
        self.id = self.mi.inventory[0]["did"]
        self.other = self.mi.inventory[1]["did"]

    async def run_cli(self,*args):
        opts = hub.parser().parse_args(args)
        with patch.object(asyncio,"sleep",return_value=None):
            return await hub.mi_request(self.mi, opts)

    async def test_local_list_has_no_did_or_private_fields(self):
        result = await self.run_cli("list")
        self.assertEqual(len(result["devices"]),1)
        self.assertNotIn("secret",json.dumps(result))
        self.assertNotIn("did",result["devices"][0])
        self.assertEqual(result["listSource"],"local")

    async def test_filtered_list(self):
        self.assertEqual(len((await self.run_cli("list","--all"))["devices"]),2)
        self.assertEqual((await self.run_cli("list","--all","--home","旧居","--online"))["devices"],[])
        self.assertEqual((await self.run_cli("list","--room","书房"))["devices"],[])

    async def test_fallback_preserves_timestamp(self):
        self.mi.fail_refresh=True
        result=await self.run_cli("list","--refresh")
        self.assertIn("426",result["warning"])
        self.assertNotIn("private",result["warning"])
        self.assertEqual((result["listSource"],result["savedTime"]),("local",120))
        self.assertEqual(len(self.mi.calls),2)

    async def test_cloud_source(self):
        result=await self.run_cli("list","--refresh")
        self.assertEqual(result["listSource"],"cloud")
        self.assertIsNone(result["warning"])

    async def test_favorites_local_only(self):
        await self.run_cli("favorite",self.other,"on")
        result=await self.run_cli("list","--favorites")
        self.assertEqual(result["devices"][0]["id"],self.other)
        self.assertEqual((hub.PREFS/"favorites.json").stat().st_mode & 0o777,0o600)
        self.assertNotIn("secret",(hub.PREFS/"favorites.json").read_text())
        self.assertFalse(self.mi.writes)
        await self.run_cli("favorite",self.other,"off")
        self.assertEqual(hub.favorites(),set())

    async def test_bad_favorites_preserved(self):
        hub.PREFS.mkdir()
        file=hub.PREFS/"favorites.json"
        file.write_text("bad data")
        with self.assertRaises(hub.Problem): await self.run_cli("favorite", self.id, "on")
        self.assertEqual(file.read_text(),"bad data")

    async def test_ambiguous_or_offline(self):
        for key in ("卧室灯",self.other,"unknown",self.id[:-1]):
            with self.assertRaises(hub.Problem): await self.run_cli("set",key,"light.on","true","--apply")
        self.assertFalse(self.mi.writes)

    async def test_private_strings_removed(self):
        result=await self.run_cli("get",self.id)
        self.assertNotIn("never show",json.dumps(result))
        self.assertNotIn("secret",json.dumps(result))
        self.assertEqual(len(result["properties"]),3)

    async def test_mismatch_id(self):
        self.mi.device["did"]="surprise"
        with self.assertRaises(hub.Problem): await self.run_cli("set",self.id,"light.on","true","--apply")
        self.assertFalse(self.mi.writes)

    async def test_no_permission(self):
        for source in [self.mi.inventory[0],self.mi.device]:
            source["agent_writable"]=False
            with self.assertRaises(hub.Problem): await self.run_cli("set",self.id,"light.on","true","--apply")
            source["agent_writable"]=True
        self.mi.device["properties"][0]["writable"]=False
        with self.assertRaises(hub.Problem): await self.run_cli("set",self.id,"light.on","true","--apply")
        self.assertFalse(self.mi.writes)

    async def test_preview_and_noop(self):
        preview=await self.run_cli("set",self.id,"2.1","on")
        self.assertFalse(preview["applied"])
        result=await self.run_cli("set",self.id,"light.on","off","--apply")
        self.assertTrue(result["unchanged"])
        self.assertFalse(self.mi.writes)

    async def test_disallowed_or_invalid_values(self):
        for key, val in [("lock.unlock","true"),("light.brightness","999"),
                         ("light.brightness","42"),("light.on","2"),("light.on","on;echo"),
                         ("2.2","2.0"),("wifi.password","abc")]:
            with self.assertRaises(hub.Problem): await self.run_cli("set",self.id,key,val,"--apply")
        self.assertFalse(self.mi.writes)

    async def test_stale(self):
        with self.assertRaises(hub.Problem):
            await self.run_cli("set",self.id,"2.1","on","--apply","--expect","1")
        self.assertFalse(self.mi.writes)

    async def test_apply_and_confirm(self):
        for prop,val in [("light.on","on"),("2.2","65")]:
            result=await self.run_cli("set",self.id,prop,val,"--apply")
            self.assertTrue(result["applied"])
        self.assertIs(self.mi.writes[0]["value"],True)
        self.assertEqual(self.mi.writes[1]["value"],65)
        self.assertEqual(self.mi.writes[1]["property"],"2.2")
        self.assertEqual(len(self.mi.writes),2)

    async def test_uncertain_no_second_send(self):
        self.mi.confirm=False
        with self.assertRaises(hub.Problem): await self.run_cli("set",self.id,"2.1","on","--apply")
        self.assertEqual(len(self.mi.writes),1)
        self.mi.fail_write=True
        with self.assertRaises(hub.Problem): await self.run_cli("set",self.id,"2.1","on","--apply")
        self.assertEqual(len(self.mi.writes),2)

    def test_car_cache_no_location_or_vin(self):
        app = Path(self.tmp.name) / "Unit.app"
        binary = app / "Contents/MacOS/Qiju"
        binary.parent.mkdir(parents=True)
        binary.touch()
        ident = hub.short_id("car", "synthetic-vehicle")
        data = dict(charge_state={"battery_level":0,"timestamp":1500000},
                    vehicle_state={"locked":False}, drive_state={"latitude":22.22,"longitude":44.44})
        entry = dict(id=ident, state="asleep", vin="FAKE-VIN", display_name="FAKE-VIN", data=data)
        reply = SimpleNamespace(stdout=json.dumps(dict(configured=True,items=[entry])).encode())
        with patch.object(hub, "APP", app), patch.object(hub, "MI", binary), patch.object(subprocess,"run",return_value=reply) as run:
            result=hub.cars(hub.parser().parse_args(["car"]))
            self.assertEqual(run.call_args.args[0],[str(binary),"--fleet-bridge"])
            self.assertEqual(json.loads(run.call_args.kwargs["input"]),dict(live=False,id=None))
            self.assertFalse(result["cars"][0]["locked"])
            self.assertEqual(result["cars"][0]["battery"],0)
            self.assertEqual(result["cars"][0]["chargeTime"],1500)
            self.assertNotIn("FAKE-VIN",json.dumps(result))
            self.assertNotIn("latitude",json.dumps(result))
            with self.assertRaises(hub.Problem):
                hub.cars(hub.parser().parse_args(["car","--id","FAKE-VIN"]))
            self.assertEqual(run.call_count,1)
            reply.stdout = b'{"configured":false,"items":[]}'
            self.assertFalse(hub.cars(hub.parser().parse_args(["car"]))["fleetConfigured"])
            with self.assertRaises(hub.Problem):
                hub.cars(hub.parser().parse_args(["car","--live"]))
            reply.stdout = json.dumps({"error":"offline"}).encode()
            with self.assertRaisesRegex(hub.Problem, "offline"):
                hub.cars(hub.parser().parse_args(["car","--live","--id",ident]))
            self.assertEqual(json.loads(run.call_args.kwargs["input"]),dict(live=True,id=ident))

    async def test_local_alias_reset(self):
        hub.set_alias(self.id, "窗边台灯", False)
        alias=await self.run_cli("get","窗边台灯")
        self.assertEqual(alias["device"]["original"],"卧室灯")
        self.assertEqual(alias["device"]["name"],"窗边台灯")
        self.assertEqual((hub.PREFS/"aliases.json").stat().st_mode & 0o777,0o600)
        hub.set_alias(self.id, None, True)
        self.assertEqual(hub.aliases(),{})
        self.assertFalse(self.mi.writes)

    async def test_ambiguous_alias_cannot_control(self):
        for ident in (self.id, self.other):
            hub.set_alias(ident,"灯",False)
        with self.assertRaises(hub.Problem): await self.run_cli("set","灯","light.on","on","--apply")
        self.assertFalse(self.mi.writes)

    def test_vehicle_alias(self):
        vehicle={"vin":"FAKE-NEW","state":"online","display_name":"原有名字"}
        ident = hub.short_id("car", vehicle["vin"])
        hub.set_alias(ident, "小车", False)
        record = hub.vehicle_record({"id":ident},{})
        self.assertEqual((record["name"], record["original"]),("小车","特斯拉 · " + ident[-4:]))
        self.assertNotIn(vehicle["vin"], (hub.PREFS/"aliases.json").read_text())

    def test_invalid_alias(self):
        for ident, name in [(self.id,self.other),(self.id,""),("invalid","name"),(self.id,"white\nspace"),(self.id, "x"*33)]:
            with self.assertRaises(hub.Problem): hub.set_alias(ident,name,False)
        self.assertFalse((hub.PREFS/"aliases.json").exists())

    async def test_native_cli_transport(self):
        response = dict(connected=True, savedTime=222.75, region="cn", deviceCount=3, homeCount=1, allowedCount=0)
        executable = Path(self.tmp.name) / "Unit.app/Contents/MacOS/Qiju"
        executable.parent.mkdir(parents=True)
        executable.touch()
        with patch.object(hub, "MI", executable), patch.object(hub, "APP", executable.parents[2]), \
                patch.object(subprocess, "run", return_value=SimpleNamespace(stdout=json.dumps({"result":response}))) as proc:
            result = await hub.mijia(hub.parser().parse_args(["account"]))
            self.assertEqual(result, response)
            self.assertEqual(proc.call_args.args[0], [str(executable), "--mi-bridge"])
            self.assertEqual(json.loads(proc.call_args.kwargs["input"]), {"method":"account","params":{}})
            self.assertEqual(proc.call_args.kwargs["stderr"], subprocess.DEVNULL)
            proc.return_value = SimpleNamespace(stdout=json.dumps({"error":"尚未登录","code":"disconnected"}))
            with self.assertRaises(hub.Problem) as error:
                await hub.mijia(hub.parser().parse_args(["list","--refresh"]))
            self.assertEqual(error.exception.code, "disconnected")
            self.assertEqual(proc.call_count, 2)

    def test_login_opens_only_signed_bundle(self):
        app = Path(self.tmp.name) / "Unit.app"
        with patch.object(hub,"APP",app),patch.object(subprocess,"run",return_value=SimpleNamespace(returncode=0)) as run:
            self.assertTrue(hub.run(hub.parser().parse_args(["login"]))["login"])
            self.assertEqual(run.call_args.args[0],["/usr/bin/open","-a",str(app),"qiju-devicehub://login"])

    async def test_allowlist_and_public_capability_are_distinct(self):
        self.mi.inventory[0]["agent_writable"] = False
        self.mi.device["agent_writable"] = False
        result = await self.run_cli("get",self.id)
        self.assertTrue(result["canControl"])
        self.assertFalse(result["device"]["permitted"])
        self.assertFalse(any("control" in p for p in result["properties"]))
        with self.assertRaises(hub.Problem):
            await self.run_cli("set",self.id,"light.on","true","--apply")
        self.assertEqual(self.mi.writes,[])

    async def test_raw_device_id_not_accepted(self):
        self.mi.inventory[0]["did"] = "remote-serial-never-export"
        with self.assertRaises(hub.Problem) as issue:
            await self.run_cli("list")
        self.assertNotIn("remote-serial", str(issue.exception))

    async def test_apply_carries_current_value_and_inventory(self):
        await self.run_cli("set",self.id,"light.brightness","55","--apply","--expect","40")
        self.assertEqual(self.mi.writes, [dict(device=self.id, property="2.2", name="light.brightness", value=55,
                                                    expected=40, savedTime=120, confirmed=True)])

    async def test_no_approval_on_ambiguous_reply(self):
        real_call = self.mi.call_tool
        async def simulated(method, args):
            if method == "set_property":
                return {"verified": 1}
            return await real_call(method, args)
        self.mi.call_tool = simulated
        with self.assertRaises(hub.Problem):
            await self.run_cli("set",self.id,"light.on","true","--apply")

    async def test_timeout_display_is_distinct_from_login_failure(self):
        real_call = self.mi.call_tool
        async def simulated(method, args):
            if method == "list_devices" and args.get("refresh"):
                raise hub.Problem("米家网络请求超时，请检查网络或代理后重试。")
            data = await real_call(method, args)
            if method == "get_device_state":
                data["directRetry"] = True
                data["source"] = "cloud"
            return data
        self.mi.call_tool = simulated
        result = await self.run_cli("list", "--refresh")
        self.assertEqual(result["listSource"], "local")
        self.assertIn("超时", result["warning"])
        self.assertNotIn("登录", result["warning"])
        self.assertFalse(result["directRetry"])
        detail = await self.run_cli("get", self.id)
        self.assertTrue(detail["directRetry"])
        self.assertEqual(detail["via"], "米家云")

    def test_invalid_command_json(self):
        process=subprocess.run([sys.executable,"-IB",hub.__file__,"set","--json"],capture_output=True)
        self.assertEqual(process.returncode,2)
        self.assertIn("error",json.loads(process.stdout))
        self.assertFalse(process.stderr)


if __name__ == "__main__":
    unittest.main()
