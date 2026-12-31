# 栖居 · DeviceHub

在 Mac 菜单栏查看米家设备和 Tesla 车况。栖居可以独立扫码登录米家。你可以在窗口里按房间查找设备，也可以让本机 Agent 查询状态。每台设备默认只读，控制权限由你在窗口里逐台开启。

[从源码运行](#在-mac-上运行) · [连接米家](#连接米家) · [Agent 与 MCP](#让本机-agent-访问米家) · [Tesla 只读接入](#查看-tesla-车况) · [栖系列](#同系列应用)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/overview-dark.png">
  <img src="Docs/overview.png" alt="栖居总览。顶部展示演示车辆的最近上报，下方按房间浏览灯、加湿器和其他模拟设备。" width="936">
</picture>

*截图使用模拟设备和车辆。栖居是独立开发的非官方客户端。使用前请确认有权访问相应设备，并了解平台服务条款。*

| 入口 | 米家 | Tesla |
| --- | --- | --- |
| 菜单栏和窗口 | 扫码登录、查看属性、授予或收回控制权限 | 设置只读授权、查看车况 |
| `qiju` 命令行 | 查清单、读属性、预览或提交已授权的操作 | 默认查最近上报，指定在线车辆后可实时查询 |
| 本机 MCP | 查设备、设收藏和别名，按授权调整属性 | 不提供车辆工具 |

## 在 Mac 上运行

需要 macOS 14 或更高版本、近期版本的 Xcode 命令行工具、macOS SDK 和 `/usr/bin/python3`。只依赖系统框架和 Python 标准库。仓库提供源码，构建时不需要填写开发者账号或下载其他米家客户端。

```sh
git clone https://github.com/RayLiu2015/DeviceHub.git
cd DeviceHub
./Scripts/build.sh
./Scripts/verify.sh --build
open ".build/栖居.app"
```

应用驻留在菜单栏。关闭窗口后可点双页图标再次打开。只想体验时，构建完成后可以跳过上面最后一行，改用下面的演示包。无需扫码或车辆令牌，所有操作都针对模拟加湿器。

```sh
./Scripts/demo.sh
open ".build/ui-test/栖居测试.app"
```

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

窗口、命令行和 MCP 共用米家登录状态与逐台授权。扫码、授予或收回设备控制权限都在栖居窗口完成。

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

首次连接可以先试一次只读查询。

> 查一下客厅加湿器现在的目标湿度，告诉我读取时间和来源。只查询，不修改。若有多台同名设备，先让我选。

`list_devices` 的 `savedTime` 表示清单保存时间。查询当前属性时，请用短 ID 调用 `get_device_state`，查看结果中的 `time` 和 `via`。读不到时请报告原因，避免把上次的在线标记当成当前状态。

**只连接你信任的 Agent。** 客户端可能把房间名和设备状态发送给模型。需要控制时，先核对具体设备、原值和目标值，要求 Agent 在你确认后再提交。只想查询时请保持设备只读。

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

**栖系列**是一组围绕个人 AI Agent 设计的应用。每款都可以单独使用。

| 应用 | 日常使用 | 和 Agent 配合 |
| --- | --- | --- |
| [栖集](https://github.com/RayLiu2015/StewardSync) | 从 iPhone 收资料，用 Apple Watch 录音 | 按会话读取腕记已输出的转写和标记 |
| [栖笺](https://github.com/RayLiu2015/Dayleaf) | 把待办贴在 Mac 桌面上 | 先查工作便笺索引，按日期读取正文 |
| [栖墨](https://github.com/RayLiu2015/Sprout) | 写草稿、搜全文、整理代码 | 复制单篇引用，读取标为「AI 可读」的草稿 |
| [栖匣](https://github.com/RayLiu2015/AppShelf) | 集中打开应用、网站和游戏 | 查找 Agent 做的作品，管理本机 Codex 任务 |
| **栖居** | 在菜单栏看米家设备和车况 | 用 MCP 查询米家，逐台授权后才能控制 |
