# 第三方代码和服务

## MijiaCore

栖居随源码提供 [Beastry/MijiaBar v0.1.16](https://github.com/Beastry/MijiaBar/tree/2da97ecdf505d4f3a9970872305ddc058054eef9/Sources/MijiaCore) 中 MijiaCore 的一部分及修改。此版本采用 MIT。[上游后续的许可变更](https://github.com/Beastry/MijiaBar/pull/111)保留了先前按 MIT 取得的副本的权利。

Copyright (c) 2026 neardws

版本、文件对照和修改记录见 [Vendor/MijiaCore/UPSTREAM.md](Vendor/MijiaCore/UPSTREAM.md)。[原 MIT 许可证](Vendor/MijiaCore/LICENSE)随源码保留。发行源码或应用时请一并保留相应的版权声明、许可及免责声明。应用包内的 `Contents/Resources` 含 `DeviceHub-LICENSE.txt`、`MijiaCore-LICENSE.txt`、`MijiaCore-SOURCE.md` 和本说明。

上游在[项目说明](https://github.com/Beastry/MijiaBar/blob/2da97ecdf505d4f3a9970872305ddc058054eef9/README.md)中感谢 [python-miio](https://github.com/rytilahti/python-miio)、[Xiaomi-cloud-tokens-extractor](https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor) 和 [ha_xiaomi_home](https://github.com/XiaoMi/ha_xiaomi_home) 提供的协议资料。栖居未引入这三个项目的程序包，也未分发上游应用、界面素材、Sparkle 或 go2rtc。

## 平台和服务

栖居使用 macOS 系统框架、系统符号及 Python 标准库。仓库不附带系统 SDK、符号字体、Python 运行时或第三方客户端程序。应用图标和车辆插图由 `Sources/Artwork.swift` 在本地绘制。

米家、小米和 Tesla 等名称仅用于描述兼容性。栖居是独立的非官方项目，未获上述品牌背书。项目的 MIT 许可只涉及本项目有权许可的内容，不授予商标使用权、云服务访问权或账号权限。连接设备前请自行核对适用地区的服务条款、API 权限与费用。只可连接本人拥有或获准管理的设备。
