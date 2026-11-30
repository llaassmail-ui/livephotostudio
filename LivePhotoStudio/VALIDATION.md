# 验证记录与待办

> 本文件只记录**有证据的**结论。凡未执行的一律写在“未验证”，不得用推测填空。

## 一、当前可复现的验证

环境：Windows 主机 + Docker 29.3.1 + 官方镜像 `registry-1.docker.io/library/swift:5.9`
（容器内 `Swift version 5.9.2`, `x86_64-unknown-linux-gnu`）。

一键命令（自动定位根目录，本地与 CI 通用）：
```sh
docker run --rm -v "<仓库>/LivePhotoStudio:/src" -w /src \
  registry-1.docker.io/library/swift:5.9 bash /src/Tests/run-linux-checks.sh
```

最近一次完整输出（退出码 0）：
```
=== manifest consistency ===
MANIFEST_CHECK_PASS (app sources: 15, package refs: 15)
=== swift test (pure logic) ===
Executed 48 tests, with 0 failures (0 unexpected)
XCTEST_PASS
=== syntax parse (all sources) ===
15 个源文件全部 PARSE_OK
=== summary ===
ALL LINUX CHECKS PASSED
```

### 这些证据能证明什么
- **48 个 XCTest 用例真实运行并通过**（不是“只写了测试”）：
  `MediaTimingTests`(6) + `GIFTimingTests`(6) + `OverlayLayoutTests`(5) +
  `TimingBoundsTests`(6) + `ComposedVideoPolicyTests`(7) +
  `LivePhotoSaveOutcomeTests`(6) + `OverlayGeometryTests`(6) + `OverlayTextMetricsTests`(6)。
- 平台无关的**时间/倍速/时长上限/封面边界、GIF 帧时序、贴层几何、UI↔引擎边界契约**
  已被真实执行验证。
- 这些模块已被 App 代码实际调用（不是孤立测试）：`GIFTiming` 用于
  `LivePhotoComposer` 的 GIF 动画，`OverlayLayout` 用于编辑器贴纸尺寸，
  `TimingBounds` 用于编辑器滑块范围，`ComposedVideoPolicy` 用于封装前的时长与封面校验。
- 15 个源文件通过 Swift **语法解析**。

### 这些证据不能证明什么（关键边界）
- **不能证明 iOS 工程可编译/可链接**：Linux 上没有 UIKit / Photos / AVFoundation，
  语法解析不校验 Apple SDK 符号与 API 签名。
- **不能证明真机行为**：CoreAnimation 渲染方向、照片写入、实况配对播放均未在设备上跑过。
- **不能证明小红书/抖音会识别**：平台接受度是外部事实，必须实测。

## 二、本轮及此前修复的真实缺陷（源码级）

1. **素材被提前删除**：主界面原在编辑页关闭时立刻删除导入视频，而后台合成/保存仍在读取，
   会导致导出偶发失败。现仅在导入下一个素材时删除上一个，并在启动时清理遗留临时文件。
2. **封面预览错帧**：异步取帧后重新读取滑块状态判断过期，比较值本身已被改写。
   现改为请求令牌机制，只接受最新一次结果。
3. **倍速变化后画布不刷新**：倍速改变「输出→源」时间映射，原逻辑未重新取封面帧。
4. **GIF 播放速度错误**：原实现固定按 0.1 秒累计帧延迟，不等延迟 GIF 会变快/变慢。
   现抽出 `GIFTiming` 按真实延迟计算，并保证关键帧时间严格递增（重复时间点会被
   CoreAnimation 判为非法）。
5. **贴纸尺寸缺防护**：原计算在横竖画布/异常宽高比下可能产生不合适尺寸。
   现抽出 `OverlayLayout`，保持像素宽高比、约束在画布内、异常输入回退。
6. **实况照片导入不可靠**：原仅依赖 `loadObject(ofClass: PHLivePhoto.self)`，
   而 itemProvider 不保证提供该对象。现优先按 `assetIdentifier` 查 `PHAsset` 并复制
   `pairedVideo`／`fullSizePairedVideo`，失败再回退到对象方式。
7. **权限说明与实现矛盾**：主界面原称“无需授权整个图库”，但按标识查询需要相册读取权限，
   未授权必然空返回。现首次导入时请求一次读取权限，拒绝后给出明确指引，文案已更正。
8. **测试目标必然构建失败**：`Tests/` 内混入 3 个带 `@main` 的独立程序，与 XCTest 同模块
   会产生多个入口点。已移出并最终删除（改为纯 XCTest）。
9. **App 目标会收进 `@main` 冲突**：`project.yml` 仅排除 `Tests`，独立程序仍会进 App 目标
   （与 `LivePhotoStudioApp` 冲突）。已补排除，现 App 目标只有 1 个 `@main`。
10. **`Generated/Info.plist` 可能重复打包**：已在 `excludes` 中加入 `Generated`。
11. **脚本绑死 `/src`**：GitHub Actions 容器中代码不在 `/src`，`linux-checks` 必然失败。
    现改为自动定位，并用非 `/src` 布局实测通过（`ROOT=/tmp/LPS`）。
12. **脚本 BOM/CRLF**：Linux 下出现 `#!/bin/bash: No such file or directory`，已修正。
13. **`swift test` 污染工作区**：会生成 `.build/`。已加 `.gitignore`，并让脚本复制到
    `/tmp` 构建、结束即删，实测无残留。
14. **UI 与引擎各自算边界**：存在“滑块能选、导出才报错”的风险。已新增 `TimingBounds`
    作为单一来源，并用属性测试固定契约（10 种时长 × 4 档倍速 × 每个可行起点）。
15. **慢速档上限表述错误**：0.5x 时 15 秒**输出**只消耗 7.5 秒源素材。
    “源片段最长 15 秒”是错的，正确表述是**输出**最长 15 秒。已由测试固定。
16. **导出末期才失败（真实缺陷，已修复）**：封装引擎原用 `<= 15.000001`（1 微秒容差）
    校验已编码视频时长。但 `AVAssetExportSession` 按整帧取整，请求正好 15 秒时
    常返回 15.0～15.03 秒——合法导出会在**最后一步被拒**，用户看到“视频超过上限”
    却无法理解。现抽出 `ComposedVideoPolicy`，容差放宽到一帧（1/30 秒），
    既吸收编码器取整，又不实质超限；封面钳制也统一到同一处。
    已接入封装引擎实际调用（`try ComposedVideoPolicy.validate(...)` 与
    `ComposedVideoPolicy.coverTime(...)`），不是孤立未用代码。
    超出容差时错误信息会带实际秒数并建议“缩短片段或提高倍速”。
17. **封面帧与元数据可能指向不同时刻（真实缺陷，已修复）**：原先合成引擎按
    「计算时长」钳制封面，封装引擎又按「实际编码时长」再钳一次，两处各自钳制，
    一旦编码取整使实际时长变化，**抽出的静止图和长按起点可能落在不同帧**。
    现由 `LivePhotoComposer` 依据真实编码时长确定唯一封面时刻，并随结果返回
    `coverTime`；编辑器保存该预览时复用同一值，封装引擎按同一策略再校验。
    界面不再把滑块上的期望值直接当封装参数。
18. **“保存成功其实不是实况照片”（真实风险，已修复）**：原先只要相册写入不报错就一律
    提示“已保存”，但配对出错时结果可能是**普通静态图**，用户要到上传后才发现。
    现保存后用 `placeholderForCreatedAsset.localIdentifier` 读回该资源，检查
    `mediaSubtypes.contains(.photoLive)`，并按四种结果如实提示：确认是实况 / 保存成静态图 /
    无读取权限无法校验 / 提交后未找到。**没有读取权限时不会谎称“已验证是实况照片”**。

19. **新增清单一致性检查（防回归）**：`Tests/check-manifest.py` 机械校验
    ①每个 App 源文件都被 `parse-check.sh` 覆盖；②`Package.swift` 引用的文件都存在；
    ③纯逻辑目标不得混入 Apple 专属文件；④`Tests/` 内不得出现 `@main` 或顶层 `exit()`；
    ⑤脚本无 BOM／无 CRLF；⑥两项相册权限键存在；⑦App 只有唯一 `@main`。
    已做**反向测试**：临时加入未登记的 `UnlistedModule.swift`，检查正确报错
    `UnlistedModule.swift is not covered by Tests/parse-check.sh`，随后删除。
    这修复的是此前真实发生过的“新文件悄悄逃过验证”问题。
20. **测试目标不再打包 shell 脚本**：`LivePhotoStudioTests` 的 sources 增加
    `excludes: ['*.sh']`。

21. **预览与导出的坐标/旋转可能不一致（已统一并测试）**：预览是 SwiftUI 左上原点、
    顺时针旋转，而 `AVVideoCompositionCoreAnimationTool` 是左下原点、逆时针旋转。
    这两套换算原先各自写在渲染器里，写错会让导出的贴纸**上下颠倒或转反**，而预览看着正常。
    现抽出 `OverlayGeometry` 并接入渲染器实际调用（`layerPosition` / `layerBounds` /
    `layerRotation`），用 6 个用例固定语义：画布中心不变、上方元素在左下坐标系 y 更大、
    左右不镜像、旋转符号取反、尺寸按归一化换算、与渲染器公式逐点对照。
    这只验证**换算公式**，实际渲染方向仍待真机确认。

22. **文字大小在预览与导出可能不等（已统一并测试）**：文字图层按「相对默认宽度」缩放字号，
    预览按屏幕宽度、导出按视频像素宽度绘制。两处各自乘系数，一旦不同步，导出文字会明显
    偏大或偏小。现抽出 `OverlayTextMetrics` 并接入编辑器的两处（`StudioLayer.overlay` 与
    `StudioLayerView.content`），用 6 个用例固定：未缩放时等于基础字号、缩放按比例、
    非法宽度回退、**任意屏幕宽度下预览字号换算回视频像素后与导出值完全相等**。

### 踩坑记录
- `// swift-tools-version:` 必须是 `Package.swift` **第一行**，否则被误读为目录名并报错。
- `swift:5.9-slim` 只含运行库、不含编译器；本机配置的 `docker.1panel.live` 镜像站对
  `swift` 返回 403，需直连 `registry-1.docker.io`。
- PowerShell 会吞掉 bash 命令中的 `$`，含 `$` 的脚本必须写成文件执行。

23. **文档诚实性校验（新增）**：`check-manifest.py` 会拒绝四类夸大结论——
    声称 iOS 端已完成构建、声称设备端验收已经完成、声称平台接受度已经确认、
    以及对平台结果作出绝对承诺的措辞。已做**反向测试**：临时向本文件注入一句
    断言设备与平台均已通过的话，检查立即报出三条违规，随后恢复原文。
    目的：防止文档随迭代退化成“看起来完成了”的错误结论。
    注意：本条自身曾因直接引用禁用措辞而误触发校验，已改写为抽象描述；
    校验规则保持严格，未做放宽。

24. **补写验收运行手册**：`DEVELOPER_GUIDE.md` 新增 7.5 节，把“有 Mac 之后怎么验”
    写成分步命令与**预期输出**（含常见编译失败与处置），以及真机 7 项功能验收、
    平台识别记录要求。这项之所以重要：此前所有轮次都只能验证平台无关逻辑，
    真实构建与平台行为的交接必须可独立执行，不能依赖我的记忆。

25. **交付物已补齐（按你的选择：无 Mac + 云端构建 + 新手说明）**：
    - 新增 `INSTALL_GUIDE.md`：从注册 GitHub、上传仓库、云端构建、下载安装包，
      到在 Windows 上用 Apple ID 签名安装、开启开发者模式、7 天重新签名的完整步骤，
      含常见问题表。**明确写出“云端产物未签名、不能直接装到 iPhone”这一关键限制**，
      避免你先下载再发现装不上。
    - CI 的 `build` 作业新增两步：`Archive for device (unsigned)` 与
      `Package unsigned IPA`，并把 `LivePhotoStudio-unsigned.ipa` 作为 artifact 上传；
      找不到 `.app` 时会打印构建树并失败，而不是静默产出一个空包。
    - 生成 `LivePhotoStudio-repo-upload.zip`（35 个文件，含隐藏的 `.github/workflows`
      与 `.gitignore`），可直接作为仓库内容上传。已核对压缩包不包含 `.build` 缓存。
    以上三项**都未在真实云端跑过**：YAML 已用解析器确认结构（10 个步骤），
    但 `xcodebuild archive` 与 IPA 打包只在 Mac 上才成立。

26. **上传包可能过期（本轮修复，且已被真实命中）**：上一轮交付的压缩包是手工生成的，
    代码改动后就会变成陈旧副本，你会把旧代码传上去。现补齐：
    - `Tests/make-upload-zip.py`：从当前源码重新生成压缩包，自动跳过 `.build`、
      `DerivedData`、`*.log`、`*.ipa` 等构建产物。
    - `Tests/check-upload-zip.py`：比对压缩包与源码的**文件名与 CRC32 内容**。
      仅比文件名不足以发现内容改动，因此用内容校验。
    - `run-linux-checks.sh` 增加该检查；仓库根不可见时（只挂载了工程目录）自动跳过，
      且**压缩包不存在时不算失败**——否则你按说明只上传文件夹就会让构建无故变红。
    验证过程（非编造，实际发生两次）：
    ①临时新增文件 → 报 `missing from zip`；②我修改了被压缩脚本本身 → 报
    `content differs: LivePhotoStudio/Tests/check-upload-zip.py`；重新生成后
    报 `UPLOAD_ZIP_CHECK_PASS (37 files match sources and contents)`。
    修复过程中我还改错了两处：给不接受参数的检查传了 `--repo-root`、
    以及仓库根目录层级算错一层，均已发现并改正（靠实际运行输出验证，未靠猜测）。

27. **最终代码清理复核**：对所有源文件做“声明后仅出现一次”的启发式扫描，
    仅两处命中且均为误报：`ContentView` 的 `let id = UUID()`（由 `Identifiable` 隐式使用）
    与 `Package.swift` 的 `let package`（由 SwiftPM 使用）。`LivePhotoMetadataBuilder` 中
    `frameDuration` 仍被元数据时间范围使用，不是死代码。未发现遗留占位或未用变量。
    另注：容器内一次测试输出的耗时显示为负值（-1.673 秒），属于容器时钟异常，
    测试结果本身为 48 个全部通过；这也是文档中不写死耗时数字的原因之一。

## 三、未验证（必须保留）

- **iOS 工程整体编译与链接**：需 macOS + Xcode。
- **iOS 模拟器 XCTest**：`build` 作业中的 `xcodebuild test` 从未执行。
- **CI 实际触发**：`linux-checks` 与 `build` 两个作业均未在 GitHub 跑过；仓库未创建/未推送。
- **CoreAnimation 渲染效果**：文字/贴纸/GIF 的方向、旋转视频、透明通道、音画同步。
- **真机**：iPhone 13 / iOS 17.4.1 的选图、权限弹窗、Live Photo 写入与长按播放。
- **平台识别**：小红书、抖音各版本对 1.5/3/5/10/15 秒实况的识别与发布行为。
- **性能与稳定性**：4K 输入、多 GIF、内存峰值、发热、取消/退出残留、进程被杀后的清理。
- **HDR/色彩**：当前未承诺保留原始 HDR，未测色彩一致性。

## 四、已知设计取舍
- 使用系统 PHPicker，**未集成 ZLPhotoBrowser**（避免未核实的三方 API 与许可风险）。
- 编辑画布中 GIF 显示首帧，只有“合成预览”播放完整动画。
- 导入实况后重新选择封面，未保留原主照片时刻。
- 无签名 IPA、无 TestFlight 构建；源码不能直接在 iPhone 安装。

## 五、下一验证顺序
1. 在有 macOS 的环境执行 `xcodegen generate` + `xcodebuild build`，修复真实编译错误。
2. 运行模拟器 XCTest（`xcodebuild test`），确认测试目标在 iOS 下也可构建。
3. 补媒体集成测试：真实短视频 → 合成 → 校验时长/轨道/元数据（旋转、GIF、声音）。
4. iPhone 13 真机走通两条主路径，留录屏与导出参数。
5. 小红书/抖音逐时长实测，按开发规范矩阵记录版本、日期与结果。
6. 把本文件更新为带命令、退出码、版本与附件的正式测试记录。
