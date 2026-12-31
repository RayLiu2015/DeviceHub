# 栖居 · DeviceHub

在 Mac 菜单栏看家里的设备和车辆。栖居可以独立扫码登录米家，按家庭、房间或收藏查找设备，也可选接入 Tesla Fleet API 查看车况。窗口、`qiju` 命令行和本机 MCP 共用米家登录状态与逐台授权。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/overview-dark.png">
  <img src="Docs/overview.png" alt="栖居总览。顶部展示演示车辆的最近上报，下方按房间浏览灯、加湿器和其他模拟设备。" width="936">
</picture>

截图由合成样本生成。栖居是独立开发的非官方客户端。使用前请确认有权访问对应设备，了解相关平台的使用条款。

## 在 Mac 上运行

需要 macOS 14 或更高版本、近期版本的 Xcode 命令行工具、macOS SDK 和 `/usr/bin/python3`。只依赖系统框架和 Python 标准库。仓库提供源码，构建时不需要填写开发者账号或下载其他米家客户端。

```sh
git clone https://github.com/RayLiu2015/DeviceHub.git
cd DeviceHub
./Scripts/build.sh
./Scripts/verify.sh --build
open ".build/栖居.app"
```

应用驻留在菜单栏。关闭窗口后可点双页图标再次打开。想先离线体验，构建后可执行 `./Scripts/demo.sh`，再打开 `.build/ui-test/栖居测试.app`。演示包只操作模拟加湿器，不连接真实设备。

**安装或更新**　先从菜单栏退出栖居，再执行以下命令。安装到 `~/Applications/栖居.app`，命令行入口为 `~/.local/bin/qiju`。如有其他同名应用或命令，安装脚本会停止。升级会在 `.build/previous-*/` 保留旧应用压缩包。

```sh
./Scripts/install.sh
./Scripts/verify.sh
"$HOME/.local/bin/qiju" --help
```

以下示例假设 `~/.local/bin` 已加入 `PATH`。只在构建目录试用时，也可以执行 `./CLI/qiju`。默认使用本地临时签名，未经过 Apple 公证。如果希望后续更新使用稳定的签名身份，可在构建前设置自己的 `SIGN_IDENTITY`。更换签名可能需要重新确认钥匙串或本地网络权限。

## 连接米家

1. 点「登录米家」，选择与手机米家 App 一致的地区。用米家扫一扫并在手机上确认。二维码只在自己电脑上使用。
2. 点击家庭或房间筛选设备。打开详情才会请求具体属性。星标与别名只保存在本机。
3. 初次登录所有设备均只读。需要控制时，在设备详情点「允许控制」并确认。可在「接入与设置」查看、收回权限。命令行和 MCP 不能自行获得授权。
4. 菜单栏展示收藏和最近的车辆上报。⌘F 搜索，⌘R 刷新，⇧⌘M 打开速览，⌘Q 退出。

```sh
qiju login
qiju account --json
qiju list --refresh --all --json
qiju list --favorites
qiju get mi-000000000000
qiju set mi-000000000000 humidifier.target-humidity 50
```

上面的短 ID 是占位符。用 `qiju list` 返回的实际短 ID 和 `get` 给出的可写属性替换。最后一行只预览。实际控制前请核对设备、属性、原值和目标值，再明确传入 `--expect 原值 --apply`。开关的原值用 0 或 1。程序校验授权、范围和当前值，只发送一次，再读取结果。无法确认时，先用 `get` 重读，不要盲目重复执行。

设备详情优先尝试局域网，必要时访问米家云。首次查询型号时可能访问公开的 MIoT 规格服务。若看不到设备详情，请核对「系统设置 → 隐私与安全 → 本地网络」。`listSource` 为 `local` 时，在线状态来自上次保存的清单。遇到登录过期或 HTTP 426 时，可重新扫码并用 `list --refresh` 核对来源与时间。

默认使用系统网络。可选的「米家云读取超时时直连重试一次」会让小米看到当前网络出口 IP。仅在米家云的只读查询超时时生效，不适用于扫码、写入、写后读回、规格下载和车辆请求。

## 让本机 Agent 访问米家

`qiju mcp` 通过标准输入输出提供服务，不监听网络端口。将 MCP 客户端的程序设为 `qiju` 的绝对路径，参数为 `mcp`。例如使用 Codex CLI 时，可以在安装后注册并检查服务。

```sh
codex mcp add qiju-mijia -- "$HOME/.local/bin/qiju" mcp
./Scripts/verify.sh --codex
```

| 工具 | 用途 |
| --- | --- |
| `account_status`、`list_homes`、`list_devices` | 查看连接状态、家庭与清单。可用 `refresh=true` 更新清单。 |
| `get_device_state` | 读取指定设备的属性。 |
| `set_favorite`、`set_alias` | 修改本机收藏、别名。 |
| `set_property` | 默认预览。提交需已有设备权限、完整设备短 ID、`expect` 和 `apply=true`。 |

MCP 不提供扫码、权限变更或车辆查询。**只连接你信任的 Agent**。传给客户端的结果可能包含房间名和设备状态，客户端也可能把它们发送给模型。请让 Agent 在执行前取得你的确认。只想查询时请保持设备只读。

## 查看 Tesla 车况

这部分可以跳过。没有车辆授权时米家和 MCP 仍可使用。

1. 使用你自己的开发者应用，按 [Fleet API 注册流程](https://developer.tesla.com/docs/fleet-api/getting-started/what-is-fleet-api)和[第三方授权说明](https://developer.tesla.com/docs/fleet-api/authentication/third-party-tokens)取得车主授权。只需车辆信息读取权限 `vehicle_device_data`。请核对[车辆所属地区](https://developer.tesla.com/docs/fleet-api/getting-started/regions-countries)。中国大陆使用[中国开发者平台](https://developer.tesla.cn/)。
2. 打开「接入与设置 → 特斯拉」，选择匹配的车辆地区，在安全输入框中填写 **Access Token** 并保存。不要填写账户密码、应用密钥或刷新令牌。栖居不提供共享开发者账号或回调服务。当前版本需要在令牌到期后手动更新。
3. 打开车库或使用 `qiju car --json`。默认从 Tesla 读取最近的上报缓存。温度、车锁和电量可能来自不同时间，界面显示各自上报时间。没有可用缓存时不会自动尝试实时请求。
4. 需要实时数据时，先确认车辆在线，再点击「在线查询」或使用 `qiju car --live --id 车辆短ID`。车辆休眠或离线时跳过。栖居不提供定位、唤醒、解锁或其他控车指令。接口调用可能产生费用，详见 [Tesla 车辆接口](https://developer.tesla.com/docs/fleet-api/endpoints/vehicle-endpoints)及[计费说明](https://developer.tesla.com/docs/fleet-api/billing-and-limits)。

## 隐私和测试

- 米家会话、清单密钥和可选的车辆授权保存在 macOS 钥匙串。设备清单和控制权限使用 AES-GCM 加密。收藏、别名与型号规格缓存在 `~/Library/Application Support/DeviceHub-Open/`，其中部分为明文。请勿分享该目录或终端原始输出。
- 需要退出时，在「接入与设置」分别退出米家、移除本机车辆授权。移除本机令牌不会替你撤销 Tesla 平台上的授权。详见[安全说明](SECURITY.md)。
- `./Scripts/test.sh` 使用合成设备、模拟车况和内存密钥，测试权限、缓存、命令行、MCP、网络请求及界面渲染。需要已登录的 macOS 图形桌面。测试不会控制真实设备。
- `./Scripts/preview.sh` 将演示图写入 `.build/`。`/usr/bin/python3 -IB Scripts/check-public.py` 检查发布文件、第三方许可和截图元数据。

## 开源许可

栖居原创代码采用 [MIT](LICENSE)。通信模块基于 [MijiaBar 的 MijiaCore](https://github.com/Beastry/MijiaBar/tree/2da97ecdf505d4f3a9970872305ddc058054eef9/Sources/MijiaCore)，Copyright (c) 2026 neardws。保留[上游 MIT 许可证](Vendor/MijiaCore/LICENSE)、[来源和修改记录](Vendor/MijiaCore/UPSTREAM.md)及[第三方声明](THIRD_PARTY_NOTICES.md)。

栖居只采用改许可前的 v0.1.16。上游后续版本改用 GPL-3.0-only，[许可变更说明](https://github.com/Beastry/MijiaBar/pull/111)明确保留此前按 MIT 取得的副本的权利。构建不会自动拉取上游新代码。

## 同系列应用

[栖集](https://github.com/RayLiu2015/StewardSync) · [栖笺](https://github.com/RayLiu2015/Dayleaf) · [栖墨](https://github.com/RayLiu2015/Sprout) · [栖匣](https://github.com/RayLiu2015/AppShelf)
