"""Isolated synthetic backend used only by the UI acceptance build. Never imports the production CLI."""
import json
from pathlib import Path
import sys
import time

assert Path(__file__).resolve().name == "demo_cli.py"
state_file = Path(__file__).resolve().parents[3] / "simulation.json"
args = [x for x in sys.argv[1:] if x != "--json"]
state = json.loads(state_file.read_text()) if state_file.is_file() else {"on":0, "humidity":45, "writes":0}
now = int(time.time())
device = dict(id="demo-only", name="模拟加湿器", original="模拟加湿器", home="演示家庭", room="测试间", model="demo.humidifier",
              category="humidifier", online=True, hidden=False, favorite=False, permitted=True)

def result():
    if args[0] == "list":
        return dict(devices=[device],listTime=now,savedTime=now,listSource="local")
    if args[0] == "car":
        return dict(cars=[],source="cached",time=now)
    assert args[1] == device["id"]
    if args[0] == "get":
        props=[
            dict(key="2.1",name="humidifier.on",label="电源",control="bool",current=state["on"],
                 text="开启" if state["on"] else "关闭"),
            dict(key="2.5",name="humidifier.target-humidity",label="目标湿度",control="int",
                 limits=[40,70,1],unit="%",current=state["humidity"],text=str(state["humidity"])+"%"),
            dict(key="3.1",name="environment.relative-humidity",label="环境湿度",text="39%"),
            dict(key="4.1",name="filter.filter-life-level",label="滤芯余量",text="81%"),
            dict(key="2.2",name="humidifier.mode",label="模式",text="恒湿"),
        ]
        return dict(device=device,properties=props,time=now,via="演示设备",canControl=True)
    if args[0] == "set":
        assert args[-1] == "--apply" and args[4] == "--expect"
        key = {"humidifier.on":"on","humidifier.target-humidity":"humidity"}[args[2]]
        assert int(args[5]) == state[key]
        state[key] = int(args[3] == "on") if key == "on" else int(args[3])
        state["writes"] += 1
        state_file.write_text(json.dumps(state))
        return dict(applied=True,unchanged=False)
    return {"error":"演示环境不提供该功能。"}

print(json.dumps(result(),ensure_ascii=False))
