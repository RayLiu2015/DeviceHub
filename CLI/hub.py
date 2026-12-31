"""栖居：独立进程访问本机米家及 Tesla Fleet，只把展示所需的字段交给前端。"""
import argparse
import asyncio
import fcntl
import hashlib
import json
import logging
import math
import os
import re
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path

VERSION = "1.3.0"
APP = Path(__file__).resolve().parents[2]
if APP.suffix != ".app":
    APP = Path(__file__).resolve().parents[1] / ".build/栖居.app"
MI = APP / "Contents/MacOS/Qiju"
PREFS = Path.home() / "Library/Application Support/DeviceHub-Open"
logging.disable(logging.CRITICAL)  # HTTP 日志含车辆标识和内部路径。


class Problem(Exception):
    """A user-facing error. Never put raw responses or tracebacks here."""
    def __init__(self, message, code=None):
        super().__init__(message)
        self.code = code


def now():
    return int(datetime.now().timestamp())


def clock(ts):
    return datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if ts else "时间未知"


def short_id(kind, raw):
    return kind + "-" + hashlib.sha256(str(raw).encode()).hexdigest()[:12]


def clean(value):
    return re.sub(r"[\x00-\x1f\x7f-\x9f]", " ", str(value or "")).strip()


def favorites():
    try:
        pins = json.loads((PREFS / "favorites.json").read_text())
        if not isinstance(pins, list) or not all(isinstance(p, str) for p in pins):
            raise ValueError
        return set(pins)
    except FileNotFoundError:
        return set()
    except (ValueError, OSError):
        raise Problem("本机收藏无法读取，已保留原文件。") from None


def update_local(store, modify):
    PREFS.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (PREFS / (store + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        value = modify()
        with tempfile.NamedTemporaryFile(mode="w", dir=PREFS, delete=False) as output:
            json.dump(value, output, ensure_ascii=False)
        os.replace(output.name, PREFS / (store + ".json"))


def favorite(ident, enabled):
    def edit():
        pins = favorites()
        (pins.add if enabled else pins.discard)(ident)
        return sorted(pins)
    update_local("favorites", edit)


def aliases():
    try:
        names = json.loads((PREFS / "aliases.json").read_text())
        if not isinstance(names, dict) or not all(isinstance(v, str) and clean(v) == v for v in names.values()):
            raise ValueError
        return names
    except FileNotFoundError:
        return {}
    except (ValueError, OSError):
        raise Problem("本机别名无法读取，已保留原文件。") from None


def set_alias(ident, name, clear):
    if not re.fullmatch(r"(mi|car)-[0-9a-f]{12}", ident):
        raise Problem("别名只接受 qiju list 或 qiju car 中的完整短 ID。")
    if clear and name is not None:
        raise Problem("清除别名时无需指定名称。")
    if not clear:
        if not name or not 1 <= len(name.strip()) <= 32 or clean(name) != name.strip() or name.startswith("-"):
            raise Problem("请提供 1 至 32 个字符的单行别名，不能以减号开头。")
        name = clean(name)
        if re.fullmatch(r"(mi|car)-[0-9a-f]{12}", name):
            raise Problem("别名不能使用设备短 ID 的格式。")
    def edit():
        names = aliases()
        if clear:
            names.pop(ident, None)
        else:
            names[ident] = name
        return names
    update_local("aliases", edit)
    return dict(id=ident, alias=None if clear else name)


def public_device(item, pins, names):
    ident = item["did"]
    if not isinstance(ident, str) or not re.fullmatch(r"mi-[0-9a-f]{12}", ident):
        raise Problem("米家设备标识无效，请刷新清单。")
    original = clean(item.get("name")) or "米家设备"
    return dict(id=ident, name=names.get(ident, original), original=original,
                home=clean(item.get("home")) or "未分配家庭", room=clean(item.get("room")) or "未分房间",
                model=clean(item.get("model")), category=clean(item.get("category")) or "other",
                online=item.get("online") is True, hidden=item.get("hidden") is True,
                favorite=ident in pins, permitted=item.get("agent_writable") is True)


def select(rows, query):
    # Never send a non-unique name or a prefix to the downstream controller.
    found = [r for r in rows if r["id"] == query] or [
        r for r in rows if query in (r["name"], r.get("original"))
    ]
    if len(found) != 1:
        raise Problem("有多个同名设备，请改用列表中的短 ID。" if found else "找不到设备，请用 qiju list --all 核对短 ID。")
    return found[0]


LABELS = {
    "on": "电源", "mode": "模式", "target-humidity": "目标湿度", "relative-humidity": "环境湿度",
    "temperature": "温度", "battery-level": "剩余电量", "fault": "故障", "brightness": "亮度",
    "color-temperature": "色温", "filter-life-level": "滤芯余量", "filter-used-time": "滤芯使用时间",
    "filter-left-time": "滤芯剩余时间", "air-dry-remain-time": "风干剩余时间", "water-level": "水位",
    "overwet-protect": "过湿保护", "screen.on": "屏幕", "screen.brightness": "屏幕亮度",
    "alarm": "提示音", "physical-controls-locked": "童锁", "delay": "定时关闭",
    "delay-time": "定时长度", "delay-remain-time": "定时剩余", "volume": "音量", "mute": "静音",
    "playing-state": "播放状态", "playback-state": "播放状态", "fan-level": "风速",
    "pm2.5-density": "PM2.5", "pm2-5-density": "PM2.5", "tds-in": "进水 TDS", "tds-out": "出水 TDS",
    "electric-current": "电流", "voltage": "电压", "power": "功率", "status": "状态",
    "self-clean": "自清洁", "clean-left-time": "自清洁剩余时间", "filter-clean": "滤芯清洁",
    "download-speed": "下载速度", "upload-speed": "上传速度", "connected-device-number": "接入设备数",
    "rssi": "信号强度", "online-time": "在线时长", "router.status": "网络状态",
    "rinse-status": "冲洗状态", "whether-have-water": "是否有水", "water-dispenser.status": "饮水机状态",
    "air-conditioner.power": "电源", "tar_temp": "设定温度", "fan_level": "风速", "ver_swing": "上下扫风",
    "load_power": "当前功率",
    "set-filter-level": "滤芯设定", "indicator-light.on": "指示灯", "night-light.on": "夜灯",
}
ZH = {"Constant Humidity": "恒湿", "Sleep": "睡眠", "Strong": "强力", "Air-dry": "风干",
      "No Faults": "正常", "No Fault": "正常", "Automatic": "自动", "Auto": "自动", "Manual": "手动",
      "Off": "关闭", "On": "开启", "Low": "低", "Medium": "中", "High": "高", "Lack Of Water": "缺水",
      "Dim": "较暗", "Normal": "标准", "Ready": "就绪", "In Progress": "进行中", "Finished": "已完成",
      "None": "无", "Clean": "清洁", "PowerOff": "关机", "Standby": "待机", "WaterOut": "出水中",
      "Icing": "制冷中", "Rinsing": "冲洗中", "Rinsed": "已冲洗", "DirtyOut": "排水中",
      "Ice": "冰水", "Warm": "温水", "Boiling": "沸水", "Idle": "空闲", "Rinse-Terminal": "冲洗终止",
      "Rinse-Complete": "冲洗完成", "No": "否", "Yes": "是", "Pause": "已暂停", "Playing": "播放中",
      "Moto Fault": "电机故障", "Pump Fault": "水泵故障", "Pump Fail": "水泵故障"}
UNITS = {"percentage": "%", "celsius": " °C", "minutes": " 分钟", "seconds": " 秒",
         "hours": " 小时", "kelvin": " K", "watt": " W", "days": " 天", "none": ""}
# The product exposes a narrow set of reversible operations. No arbitrary actions.
ALLOWED = {
    "light.on": "bool", "light.brightness": "int", "light.color-temperature": "int",
    "humidifier.on": "bool", "humidifier.target-humidity": "int",
    "air-purifier.on": "bool", "fan.on": "bool", "speaker.mute": "bool",
}


def prop_view(p, permitted):
    name = clean(p.get("name"))
    val = p.get("value")
    label = LABELS.get(name, LABELS.get(name.split(".")[-1], clean(p.get("description")) or name))
    unit = UNITS.get(p.get("unit"), clean(p.get("unit")))
    text = "—"
    if type(val) is bool:
        text = "开启" if val else "关闭"
    elif type(val) in (int, float) and math.isfinite(val):
        option = next((clean(o.get("description")) for o in p.get("options") or [] if o.get("value") == val), "")
        text = ZH.get(option, option) if option else f"{val:g}{unit}"
    # String properties can contain network credentials and private text.
    row = {"key": clean(p.get("key")), "name": name, "label": label, "text": text}
    if not (permitted and p.get("writable") is True and row["key"]):
        return row
    kind = ALLOWED.get(name)
    if kind == "bool" and type(val) is bool and p.get("format") == "bool":
        row.update(control=kind, current=int(val))
    if kind == "int" and type(val) is int and re.fullmatch(r"u?int(8|16|32|64)", str(p.get("format"))):
        limits = p.get("range") or []
        if (len(limits) == 3 and all(type(x) is int for x in limits)
                and 0 <= limits[0] <= val <= limits[1] <= 20000 and 0 < limits[2] <= limits[1] - limits[0]
                and not p.get("options")):
            row.update(control=kind, current=val, limits=limits, unit=unit)
    return row


def detail(device, data, did):
    if data.get("did") != did:
        raise Problem("设备标识不一致，请刷新列表。")
    permitted = (device["permitted"] and device["online"] and data.get("agent_writable") is True
                 and data.get("online") is True)
    props = [prop_view(p, permitted) for p in data.get("properties", [])
             if type(p.get("value")) in (bool, float, int)]
    supported = any(prop_view(p, True).get("control") for p in data.get("properties", []))
    return dict(device={**device, "permitted": permitted}, properties=props, canControl=supported, time=now(),
                directRetry=data.get("directRetry") is True,
                via={"lan": "局域网", "cloud": "米家云"}.get(str(data.get("source", "")).lower(), "米家"))


def change(info, key, raw, expected):
    props = info["properties"]
    matches = [p for p in props if key in (p["key"], p["name"])]
    if len(matches) != 1 or not matches[0].get("control"):
        raise Problem("此属性不可控制，请核对设备状态、栖居控制权限和 qiju get 的可写标记。")
    prop = matches[0]
    if expected is not None and prop["current"] != expected:
        raise Problem("设备状态已改变，请刷新后重新确认。")
    if prop["control"] == "bool":
        if raw.lower() not in ("on", "off", "true", "false"):
            raise Problem("开关值请使用 on 或 off。")
        value = raw.lower() in ("on", "true")
    else:
        lo, hi, step = prop["limits"]
        if not re.fullmatch(r"[0-9]{1,5}", raw) or not lo <= int(raw) <= hi or (int(raw) - lo) % step:
            raise Problem(f"请输入 {lo} 到 {hi} 的整数，步长为 {step}。")
        value = int(raw)
    return prop, value


class NativeSession:
    async def call_tool(self, method, params):
        if APP.suffix != ".app" or not MI.is_file():
            raise Problem("缺少栖居内置的米家模块，请重新安装栖居。")
        try:
            request = json.dumps(dict(method=method, params=params), allow_nan=False).encode()
            reply = subprocess.run([str(MI), "--mi-bridge"], input=request, stdout=subprocess.PIPE,
                                   stderr=subprocess.DEVNULL, timeout=60, check=True)
            envelope = json.loads(reply.stdout)
            if "error" in envelope:
                raise Problem(envelope["error"], envelope.get("code"))
            return envelope["result"]
        except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
            if method == "set_property":
                raise Problem("未能确认写入结果，请先重新读取设备状态，避免重复发送。") from None
            raise Problem("栖居米家模块无响应，请检查本机接入和网络。") from None


async def call(session, tool, **args):
    return await session.call_tool(tool, args)


async def mi_request(session, args):
    if args.cmd == "account":
        return await call(session, "account")
    refresh = getattr(args, "refresh", False)
    warning = None
    try:
        inventory = await call(session, "list_devices", refresh=refresh)
    except Problem as exc:
        if not refresh or exc.code == "disconnected":
            raise
        reason = re.search(r"HTTP [0-9]{3}", str(exc))
        code = f"（{reason[0]}）" if reason else ""
        if "超时" in str(exc):
            code = "（连接超时）"
        elif "代理" in str(exc):
            code = "（网络或代理连接失败）"
        warning = f"米家云刷新失败{code}，在线状态来自本机清单。"
        if (reason and reason[0] == "HTTP 426") or "登录" in str(exc):
            warning += "请在栖居重新扫码登录。"
        inventory = await call(session, "list_devices", refresh=False)
    original = inventory["devices"]
    saved = inventory["savedTime"]
    pins = favorites()
    names = aliases()
    devices = [public_device(x, pins, names) for x in original]
    if args.cmd in ("list", "status"):
        devices = [d for d in devices if (args.all or not d["hidden"] or d["favorite"])
                   and (not args.online or d["online"]) and (not args.home or d["home"] == args.home)
                   and (not args.room or d["room"] == args.room) and (not args.favorites or d["favorite"])]
        return dict(devices=devices, listTime=now(), savedTime=saved, region=inventory.get("region"), connected=True, online=sum(d["online"] for d in devices),
                    directRetry=inventory.get("directRetry") is True, listSource="cloud" if refresh and not warning else "local", warning=warning)
    device = select(devices, args.device)
    if args.cmd == "favorite":
        favorite(device["id"], args.state == "on")
        return dict(device={**device, "favorite": args.state == "on"})
    if not device["online"]:
        raise Problem("米家显示设备离线，请刷新列表或检查供电。")
    did = device["id"]
    data = await call(session, "get_device_state", device=did)
    info = detail(device, data, did)
    if args.cmd == "get":
        return info
    prop, value = change(info, args.property, args.value, args.expect)
    plan = dict(device=device, property=prop, target=value, applied=False)
    if not args.apply or prop["current"] == int(value):
        return {**plan, "unchanged": prop["current"] == int(value)}
    try:
        reply = await call(session, "set_property", device=did, property=prop["key"], value=value,
                           confirmed=True, expected=prop["current"], name=prop["name"], savedTime=saved)
        if isinstance(reply, dict) and reply.get("verified") is True:
            return {**plan, "applied": True, "unchanged": False}
    except Problem:
        raise
    except Exception:
        pass
    raise Problem("未能确认写入结果，请先读取设备状态，避免重复发送。")


async def mijia(args):
    return await mi_request(NativeSession(), args)


def vehicle_record(item, result):
    charge = result.get("charge_state") or {}
    climate = result.get("climate_state") or {}
    state = result.get("vehicle_state") or {}

    def stamp(group):
        ts = group.get("timestamp")
        return int(ts / 1000) if type(ts) in (float, int) and 0 < ts < 4e12 else None

    def numeric(group, key):
        val = group.get(key)
        if type(val) in (int, float) and math.isfinite(val):
            return val

    def boolean(group, key):
        return group.get(key) if type(group.get(key)) is bool else None

    ident = item["id"]
    if not re.fullmatch(r"car-[0-9a-f]{12}", ident):
        raise Problem("车辆短 ID 无效，请重新查询。")
    name = "特斯拉 · " + ident[-4:]
    return dict(id=ident, name=aliases().get(ident, name), original=name,
                state={"online": "在线", "offline": "离线", "asleep": "休眠"}.get(item.get("state"), "状态未知"),
                battery=numeric(charge, "battery_level"), limit=numeric(charge, "charge_limit_soc"),
                charging={"Charging": "充电中", "Complete": "已充满", "Disconnected": "未接电源",
                          "Stopped": "充电已停止", "Starting": "准备充电", "NoPower": "无供电"}.get(
                              charge.get("charging_state"), "充电状态未知"),
                power=numeric(charge, "charger_power"), remaining=numeric(charge, "time_to_full_charge"),
                locked=boolean(state, "locked"), sentry=boolean(state, "sentry_mode"),
                ac=boolean(climate, "is_climate_on"), inside=numeric(climate, "inside_temp"),
                outside=numeric(climate, "outside_temp"), chargeTime=stamp(charge),
                climateTime=stamp(climate), vehicleTime=stamp(state))


def cars(args):
    if APP.suffix != ".app" or not MI.is_file():
        raise Problem("缺少栖居内置的车辆读取模块，请先构建栖居。")
    live, ident = getattr(args, "live", False), getattr(args, "id", None)
    if ident is not None and not re.fullmatch(r"car-[0-9a-f]{12}", ident):
        raise Problem("请使用 qiju car 显示的车辆短 ID。")
    try:
        request = json.dumps(dict(live=live, id=ident)).encode()
        reply = subprocess.run([str(MI), "--fleet-bridge"], input=request, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, timeout=65, check=True)
        result = json.loads(reply.stdout)
        if "error" in result:
            raise Problem(result["error"])
        if not result["configured"] and (live or ident):
            raise Problem("尚未连接特斯拉，请在栖居的「接入与设置」中接入。")
        rows = []
        for item in result["items"]:
            record = vehicle_record(item, item.get("data") or {})
            if item.get("error"):
                record["error"] = item["error"]
            rows.append(record)
        return dict(cars=rows, fleetConfigured=result["configured"], source="live" if live else "cached", time=now())
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
        raise Problem("无法读取车辆数据，请检查授权和网络。") from None



class CommandParser(argparse.ArgumentParser):
    def error(self, message):
        if "--json" in sys.argv[1:]:
            print(json.dumps({"error": message}, ensure_ascii=False))
            sys.exit(2)
        super().error(message)


def parser():
    p = CommandParser(prog="qiju", description="栖居 · 管理米家设备和特斯拉。所有命令都支持 --json。")
    p.add_argument("--version", action="version", version="栖居 " + VERSION)
    p.add_argument("--json", action="store_true", help="输出 JSON，可放在子命令前或后")
    sub = p.add_subparsers(dest="cmd", required=True)
    for name, msg in [("status", "家与车概览"), ("list", "米家设备，默认折叠离线设备")]:
        q = sub.add_parser(name, help=msg)
        q.add_argument("--home", help="按家庭筛选")
        q.add_argument("--room", help="按房间筛选")
        q.add_argument("--online", action="store_true", help="仅在线设备")
        q.add_argument("--favorites", action="store_true", help="仅本机收藏")
        q.add_argument("--all", action="store_true", help="包含离线设备")
        q.add_argument("--refresh", action="store_true", help="从米家刷新清单")
    for name, msg in [("get", "读取设备属性和可操作项"), ("favorite", "修改本机收藏"), ("set", "预览修改，加 --apply 才执行")]:
        q = sub.add_parser(name, help=msg)
        q.add_argument("device", help="设备短 ID 或唯一全名")
        if name == "favorite":
            q.add_argument("state", choices=["on", "off"])
        if name == "set":
            q.add_argument("property", help="如 humidifier.on 或 2.1")
            q.add_argument("value", help="on、off 或范围内的整数")
            q.add_argument("--expect", type=int, help="要求原值一致，开关用 0 或 1")
            q.add_argument("--apply", action="store_true", help="发送修改并读回验证")
    alias = sub.add_parser("alias", help="设置本机设备或车辆别名，不修改源平台")
    alias.add_argument("id", help="车辆或设备短 ID")
    alias.add_argument("name", nargs="?", help="本机别名")
    alias.add_argument("--clear", action="store_true", help="恢复源平台名称")
    car = sub.add_parser("car", help="特斯拉状态，默认缓存，不查询位置")
    car.add_argument("--id", help="车辆短 ID")
    car.add_argument("--live", action="store_true", help="仅在车辆在线时请求实时数据")
    sub.add_parser("login", help="在栖居窗口扫码登录米家")
    sub.add_parser("account", help="查看栖居本机米家登录、地区和授权数量")
    sub.add_parser("mcp", help="启动栖居米家 MCP 服务（本机标准输入输出）")
    sub.add_parser("open", help="打开管理窗口")
    return p


def display(result):
    if result.get("login"):
        print("请在栖居窗口用手机米家 App 扫码并确认。")
    if "connected" in result and "devices" not in result:
        if result["connected"]:
            print(f'米家 · 本机已登录（{result["region"]}） · {result["homeCount"]} 个家庭 · {result["deviceCount"]} 台设备 · {result["allowedCount"]} 台允许控制 · 同步于 {clock(result["savedTime"])}')
        else:
            print("米家 · 尚未登录，运行 qiju login 扫码接入。")
    if "alias" in result:
        print(result["id"], "·", result["alias"] or "已恢复原名")
    if "devices" in result:
        source = "米家云" if result["listSource"] == "cloud" else "本机清单"
        if result.get("directRetry"): source += "（直连重试）"
        print(f'米家 · {result["online"]}/{len(result["devices"])} 在线 · {source} {clock(result["savedTime"])}')
        if result.get("warning"):
            print(result["warning"], file=sys.stderr)
        for d in result["devices"]:
            print("★" if d["favorite"] else " ", "●" if d["online"] else "○", d["id"],
                  d["home"] + " · " + d["room"], d["name"], "（默认折叠）" if d["hidden"] else "")
    if "cars" in result:
        print("特斯拉 · " + ("最近上报" if result["source"] == "cached" else "在线查询"))
        if not result["cars"]:
            print("没有已授权车辆" if result.get("fleetConfigured") else "尚未连接，可在栖居的「接入与设置」中接入。")
        for c in result["cars"]:
            print(c["id"], c["name"], "·", c["state"])
            if c.get("error"):
                print(" ", c["error"])
                continue
            number = lambda v, u: f"{v:g}{u}" if v is not None else "未知"
            print(" ", clock(c["chargeTime"]), "电量", number(c["battery"], "%"), "·", c["charging"],
                  "· 上限", number(c["limit"], "%"), "·", number(c["power"], " kW"))
            print(" ", clock(c["vehicleTime"]), {True: "已上锁", False: "未上锁", None: "车锁未知"}[c["locked"]],
                  "· 哨兵", {True: "开", False: "关", None: "未知"}[c["sentry"]])
            print(" ", clock(c["climateTime"]), "空调", {True: "开", False: "关", None: "未知"}[c["ac"]],
                  "· 车内", number(c["inside"], "°C"), "· 车外", number(c["outside"], "°C"))
    if "device" in result:
        d = result["device"]
        print(d["name"], "·", d["home"], "·", d["room"], "★" if d["favorite"] else "")
        if "via" in result:
            print(result["via"] + ("（直连重试）" if result.get("directRetry") else ""), clock(result["time"]))
        for attr in result.get("properties", []):
            tip = ""
            if "control" in attr:
                tip = "可写 " + ("on/off" if attr["control"] == "bool" else "{}–{}，步长 {}".format(*attr["limits"]))
            print(attr["key"], attr["name"], attr["label"], attr["text"], tip)
        if "applied" in result:
            print(result["property"]["label"], result["property"]["text"], "→", result["target"])
            print("已读回确认" if result["applied"] else "当前已是目标值" if result["unchanged"] else "仅预览，添加 --apply 才会执行")
    for err in result.get("errors", []):
        print(err, file=sys.stderr)


def run(args):
    if args.cmd == "alias":
        return set_alias(args.id, args.name, args.clear)
    if args.cmd in ("open", "login"):
        app = APP
        cmd = ["/usr/bin/open", str(app)]
        if args.cmd == "login":
            cmd = ["/usr/bin/open", "-a", str(app), "qiju-devicehub://login"]
        if subprocess.run(cmd, stderr=subprocess.DEVNULL).returncode:
            raise Problem("无法打开栖居，请检查应用是否已安装。")
        return {"opened": True, "login": args.cmd == "login"}
    if args.cmd == "car":
        return cars(args)
    if args.cmd != "status":
        return asyncio.run(mijia(args))
    combined = {"errors": []}
    for request in (lambda: asyncio.run(mijia(args)), lambda: cars(args)):
        try:
            combined.update(request())
        except Problem as exc:
            combined["errors"].append(str(exc))
        except Exception:
            combined["errors"].append("部分数据源不可用，请检查依赖和登录。")
    return combined


def main():
    raw = sys.argv[1:] or ["--help"]
    as_json = "--json" in raw
    args = parser().parse_args([x for x in raw if x != "--json"])
    os.umask(0o077)
    if args.cmd == "mcp":
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        from qiju_mcp import serve
        serve(sys.modules[__name__], sys.stdin.buffer, sys.stdout.buffer)
        return 0
    try:
        data = run(args)
        if as_json:
            print(json.dumps(data, ensure_ascii=False, allow_nan=False))
        else:
            display(data)
        return int(bool(data.get("errors") or data.get("warning") or any(c.get("error") for c in data.get("cars", []))))
    except Exception as exc:
        message = str(exc) if isinstance(exc, Problem) else "操作失败，请检查接入环境和网络后重试。"
        if as_json:
            failure = {"error": message}
            if isinstance(exc, Problem) and exc.code:
                failure["code"] = exc.code
            print(json.dumps(failure, ensure_ascii=False))
        else:
            print(message, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
