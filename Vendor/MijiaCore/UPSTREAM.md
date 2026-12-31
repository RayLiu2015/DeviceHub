# MijiaCore 来源和修改

本目录含 [Beastry/MijiaBar v0.1.16](https://github.com/Beastry/MijiaBar/tree/2da97ecdf505d4f3a9970872305ddc058054eef9/Sources/MijiaCore) 的部分 Swift 通信代码，固定提交为 `2da97ecdf505d4f3a9970872305ddc058054eef9`。

Copyright (c) 2026 neardws

保留上游 [MIT 许可证全文](LICENSE)。可与[该提交的原文件](https://github.com/Beastry/MijiaBar/blob/2da97ecdf505d4f3a9970872305ddc058054eef9/LICENSE)核对。构建时把许可和来源一同放入应用的 Resources 目录。

## 许可范围

上游在 2026 年 11 月 14 日改用 GPL-3.0-only。[上游说明的第 3 节](https://github.com/Beastry/MijiaBar/blob/cb7229d22edb6183aa98a92d23ba695c97f27227/LICENSES/GPL-3.0-only.txt#L39-L59)确认，先前按 MIT 取得的副本继续保有相应权利。本目录只基于变更前的 v0.1.16。该版本的 LICENSE 与上游保留的 [MIT-legacy.txt](https://github.com/Beastry/MijiaBar/blob/cb7229d22edb6183aa98a92d23ba695c97f27227/LICENSES/MIT-legacy.txt) 逐字节一致，SHA-256 为 `93c697871c172b6c62e34709157e4a986f6ac4817ea596e63c0569dbf63c7358`。

构建不会从上游下载或合并代码。后续若采用其他提交，须重新核对相应版本及其依赖的许可，不能沿用本次判断。

## 源码对照

| 本目录文件 | 来源与改动 |
| --- | --- |
| `XiaomiCloud.swift` | 来自同名文件。保留扫码、家庭和设备、属性接口，调整临时会话、登录地址检查、超时及写入结果核验。 |
| `MiIO.swift` | 基于同名文件，保留局域网通信。 |
| `Controller.swift` | 基于同名文件，保留状态读取和传输选择。由栖居执行属性授权、单次写入和读回。 |
| `Spec.swift` | 基于同名文件，限制型号文件名，缓存公开规格，只请求有关的数值和开关属性。 |
| `Models.swift` | 从上游 `Store.swift` 等文件提取通信需要的模型。会话和资料库由栖居独立管理。 |
| `Util.swift` | 截取同名文件中的辅助函数，调整提示文案。 |
| `Paths.swift`、`ReadRoute.swift` | 栖居新增。使用独立的公开规格目录，并为部分只读请求提供默认关闭的超时直连重试选项。 |
| `SpecIndexCache.swift` | 栖居新增。以带时间戳的属性列表存放公开型号与类型的映射，下载失败时可使用已有索引。 |

没有打包上游应用、图标、界面、美术资源、自动更新器或客户端配置。移除了通用设备动作、直播凭证和自动重发写入的入口。调整本目录时应保留来源、原版权声明和许可全文，并复查新增代码的授权。
