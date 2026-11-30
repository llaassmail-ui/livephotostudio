# 需求追溯表（防返工用）

每一行把「你要的功能」对应到「代码在哪」和「有没有被验证」。状态只有三种：
**已测**（有真实执行的证据）、**待真机**（代码已接入但只有设备能确认）、**待平台**（外部平台行为，无法本地验证）。

行号以本文写作时的代码为准；若后续改动导致偏移，用函数名或关键字搜索同一定位。

| 编号 | 你要的功能 | 实现位置（行号可查） | 验证状态 |
|---|---|---|---|
| R01 | 视频转实况图：选本地视频 | `ContentView.swift:20` 导入按钮；`ZLPhotoPickerWrapper.swift:43` 复制视频文件 | 待真机 |
| R02 | 片段裁剪 | `LivePhotoEditorView.swift:183` 起点滑块、`:186` 长度滑块；`MediaTiming.swift:29` 校验区间 | 已测（区间与边界）／待真机（界面手感） |
| R03 | **输出**最长 15 秒 | `MediaTiming.swift:29`；`ComposedVideoPolicy.swift:11` | 已测（含 15.001 拒绝） |
| R04 | 四档倍速 0.5/1/1.5/2 | `MediaTiming.swift:25`；`LivePhotoComposer.swift:28` 引擎再校验；`LivePhotoComposer.swift:53` 时间轴缩放 | 已测（时长与映射）／待真机（音画同步） |
| R05 | 一键静音 | `LivePhotoComposer.swift:43` | 待真机（听感） |
| R06 | 选封面帧 | `LivePhotoEditorView.swift:189` 封面滑块、`:66` 封面边界；`ComposedVideoPolicy.swift:41` | 已测（封面不落在末帧）／待真机（画面） |
| R07 | 实况图加文字 | `LivePhotoComposer.swift:104`；`LivePhotoEditorView.swift:237`；字号换算见 `OverlayTextMetrics.swift` | 已测（字号等价）／待真机（字体渲染方向） |
| R08 | 加图片贴纸 | `LivePhotoComposer.swift:110`；`LivePhotoEditorView.swift:86,123` 两种导入 | 已测（尺寸几何）／待真机（透明通道） |
| R09 | 加 GIF 动图 | `LivePhotoComposer.swift:114-130`；`GIFTiming.swift` | 已测（帧时序与修复非法延迟）／待真机（实际播放） |
| R10 | 图层拖动 | `LivePhotoEditorView.swift:338` | 待真机（多点手势） |
| R11 | 图层缩放 | `LivePhotoEditorView.swift:345`；缩放后字号随宽度变化见 `OverlayTextMetrics.swift` | 已测（字号随缩放）／待真机（手感） |
| R12 | 图层旋转 | `LivePhotoEditorView.swift:353`；`OverlayGeometry.swift` 负责预览→渲染的方向换算 | 已测（换算公式）／待真机（实际渲染方向） |
| R13 | 动态元素全程显示 | `LivePhotoComposer.swift` 使用 `AVVideoCompositionCoreAnimationTool` 逐帧渲染 | 待真机（关键验收项） |
| R14 | 保存为新实况照片（不改原件） | `LivePhotoMetadataBuilder.swift:45` 创建新资源 | 待真机 |
| R15 | 保存后如实告知是否真是实况 | `LivePhotoMetadataBuilder.swift:67` 读回校验；`LivePhotoSaveOutcome.swift` | 已测（判定逻辑）／待真机（真实结果） |
| R16 | 小红书／抖音能识别 | `LivePhotoMetadataBuilder.swift:86,104,121,133` 配对标识与封面时刻 | **待平台**（必须实测，本地无法证明） |
| R17 | 导入实况照片并编辑 | `ContentView.swift:21` 入口；`ZLPhotoPickerWrapper.swift:63` 导入、`:77,108` 取配对视频 | 待真机 |
| R18 | 素材被提前删除的风险 | `ContentView.swift:53,58` 生命周期与清理 | 已测（静态审查后修复） |

## 关于 R16（最重要也最不能自证的一条）
代码里写的 `MakerApple["17"]`、`contentIdentifier`、`still-image-time` 属于**实现手段**，
它们只保证文件结构看起来像实况照片。**平台是否接受，只能把文件真发一次才知道。**
因此 R16 永远保持“待平台”，直到有人用 iPhone 13 实际上传并记录结果。

## 交付与安装
- 安装步骤见 `INSTALL_GUIDE.md`（无 Mac 也能做：GitHub 云端构建 + Windows 签名）。
- **R16 的实测入口就在这里**：装好后按 `DEVELOPER_GUIDE.md` 7.5 节第 7 步上传平台。

## 使用方式
- 想确认某个功能没被漏掉：在表里找对应行，按行号打开文件核对。
- 想在真机上验：按 `DEVELOPER_GUIDE.md` 第 6 节的 T01–T10 顺序做。
- 每次改动后：跑 `Tests/run-linux-checks.sh`，它只覆盖“已测”那一列；
  “待真机/待平台”不会因为检查变绿而自动变成已测。
