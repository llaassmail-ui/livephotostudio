# 实况工坊：开发与验收规范 v0.2

## 0. 真实性与当前状态
本文件替代先前版本。项目是开发中的原生 iOS 应用，不是已经过真机验收的产品。此前“全部完成”“严格适配平台”“100%一致”“倍速已完成”的部分汇报没有测试证据，不作为验收依据。
目前 Windows 主机没有 Swift/Xcode；只建立源码、XcodeGen 工程配置及 XCTest/CI。生成配置不等于已编译。不得将未签名构建称为可安装 IPA。

## 1. 需求基线及决策
- 使用者：不懂开发的个人用户；设备 iPhone 13 / iOS 17.4.1。工程最低 iOS 17.0，避免无需求的向下兼容。
- R01：本地视频选取、片段裁剪，最终输出最长15秒。
- R02：速度 0.5/1/1.5/2 倍；输出时长=选中源片段时长/速度。例：30秒源片段2倍=15秒；8秒源片段0.5倍=16秒，应拒绝或让用户调整，不能无提示截断。
- R03：选择输出时间轴封面、保留声音/静音。变速后同步声音，音质需听测。
- R04：导入Live Photo，以其配对视频编辑；文字、用户图片、GIF贯穿动态视频。支持选中、移动、缩放、旋转、删除。
- R05：封面来自最终合成视频；保存新的照片，不修改原件。
- R06：小红书、抖音上传识别是产品目标，不是已验证事实。系统能播放不等于平台能识别；15秒尤其需要验证。
- R07：个人安装。签名、账号和设备权限不能绕过；TestFlight需开发者计划、构建上传和相应审核，构建通常90天有效。

### 参考产品与方案选择
LIVESMOBILE 是用户指定交互参考，intoLive仅为候选对标；未完成产品实机调研，禁止描述已核验其付费项、最大时长或私有封装策略。采用 SwiftUI/UIKit + Photos/AVFoundation/ImageIO，避免跨平台桥接成本。ZLPhotoBrowser是用户提出的参考开源库，不是必须依赖；当前使用系统PHPicker减少第三方API及维护风险。若后续接入它，必须先查固定版本API与许可，不允许猜测。

### 暂定范围与限制
不做批量、账号、云上传、自动发布、付费、水印、滤镜商城。所有媒体在设备本地处理。编辑画布GIF目前展示首帧；“合成预览”才是动画最终效果，不得用静态占位声称实时动态预览。长视频/4K/HDR输入需性能验证；当前未承诺保留HDR或原始画质。实况导入暂重新选择封面，不承诺保留原主照片和非破坏编辑历史。

## 2. 绝对红线
1. 不伪造编译、测试、安装、平台识别或对标调研记录；未经验证显示“待验证”。
2. 不修改、删除源相册照片；只创建新资源，不上传用户媒体或记录敏感路径。
3. 每次配对新UUID，JPEG MakerApple 17与MOV content.identifier相同；MOV有SInt8 still-image-time定时元数据。该结构是必要实现策略，不是第三方接收保证。
4. 封面、视频画幅和叠层一致；源时间与输出时间不可混用，封面不能取排他性终点。GIF按真实帧间隔，不能固定0.1秒。
5. 引擎再次校验最终15秒上限、合法速度与源范围；UI限制不可代替引擎验证。
6. 重工作不堵主线程；状态仅主线程修改，异步结果须防止旧任务覆盖新参数；操作失败须结束忙碌状态并提示。
7. 配对临时文件成功/失败清理；合成成功MOV由调用者持有并清理。取消、退出和缓存淘汰也需覆盖。进程被杀后的残留需后续清理策略。
8. 权限拒绝、iCloud断网、资源损坏必须可退出重试；不得无限等待或重复保存。
9. 禁止私有API、绕过签名、上传凭据。Windows容器不能提供苹果内核或Xcode；云Mac需真实可访问资源和授权。
10. 任一P0/P1缺陷未关闭，不宣布最终交付。

## 3. 模块与接口契约
- ContentView：入口与临时导入生命周期；系统选择器封装保留历史文件名ZLPhotoPickerWrapper。
- LivePhotoEditorView：共享编辑器；VideoToLiveView委托共享编辑器。
- MediaTiming：纯Foundation时间校验/映射，单元测试基线。
- LivePhotoComposer：输入源URL、源timeRange、输出stillImageTime、playbackSpeed Float、muteAudio和叠层；主线程一次Result完成。返回image/videoURL，成功URL由调用者释放。
- Overlay坐标左上原点、归一化中心及尺寸；rotation顺时针弧度；字体转换为输出像素。预览和导出必须用同一数据模型。
- LivePhotoMetadataBuilder：以同UUID配对并保存；只清理自己创建的JPEG/MOV，不删调用方素材。
- project.yml：XcodeGen工程来源；禁止手改生成工程后不反向同步配置。

## 4. 编写与变更规范
Swift 5语言模式、Xcode15+、iOS17 SDK API。命名说明源/输出单位，时间Double仅在边界转换CMTime。函数错误使用throws/Result，不静默返回；try?只限最佳努力清理且不得隐瞒主操作失败。大函数按资源获取/校验/渲染/保存拆分。每次修复先加复现测试；修改时序必跑MediaTimingTests；修改UI必测屏幕/手势；修改封装必测元数据和真实Photos资源。
依赖锁版本，升级单独提交。多人写入范围不重叠；集成者读取最终差异后验证。日志不得包含原照片内容、账号或签名密钥。

## 5. 防返工流程与质量门
G0需求：每条R编号对应测试；假设写明，不将建议当成用户已确认。
G1静态：不存在占位按钮、冲突标记、未接入参数、缺失权限；编译前review接口和生命周期。
G2编译：XcodeGen生成、无签名iOS build成功；保存Xcode/SDK版本、commit、命令、退出码及日志。编译通过不是安装成功。
无Mac时的最低限度验证（已建立，不等于G2）：用官方 `swift:5.9` Docker 镜像执行
`swiftc -O MediaTiming.swift Tests/MediaTimingHarness.swift` 验证时间逻辑，
并用 `Tests/parse-check.sh`（`swiftc -parse`）检查各源文件语法。两者只能证明 Swift
语法与纯逻辑正确，**不能证明 UIKit/Photos/AVFoundation API 可用或工程可链接**。

## 5.1 本机可复现命令
```sh
docker run --rm -v "本仓库/LivePhotoStudio:/src" -w /src registry-1.docker.io/library/swift:5.9 \
  bash /src/Tests/run-linux-checks.sh
```
该脚本依次跑 `Tools/` 下三个纯逻辑 harness 与 `Tests/parse-check.sh` 语法检查。
注意：`swift:5.9-slim` 不含编译器；部分国内镜像站对 `swift` 返回 403，需直连官方仓库。

### 目录约定（防止 target 冲突）
- `LivePhotoStudio/*.swift`：App target 源码。
- `LivePhotoStudio/Tests/*.swift`：**只放 XCTest 文件**，不得含 `@main` 或顶层 `exit()`。
- `LivePhotoStudio/Package.swift`：仅把平台无关逻辑打成 SwiftPM 库，供 Linux 跑 XCTest。
- `Tests/*.sh`：Linux 侧脚本，必须无 BOM、LF 换行。
- 不要再新增 `Tools/` 之类的独立 `@main` 程序；XCTest 已能覆盖同等断言。

### 可测性要求
新逻辑凡不依赖 UIKit/Photos/AVFoundation，应放进纯 Foundation 模块并加入
`Package.swift` 的 `sources`，确保能在 Linux 上被 `swift test` 验证。
依赖 Apple 框架的部分无法在此环境验证，必须在 `VALIDATION.md` 中标注为待验证。
G3自动：XCTest所有用例通过；失败修复后全量重跑，保存xcresult。
G4模拟器：两入口、取消、文本输入、删除、旋转、预览及失败路径。不以模拟器替代真实相册/平台验收。
G5真机：iPhone13 iOS17.4.1所有核心路径和资源异常；录屏、导出参数、耗时、崩溃日志留证。
G6平台：按下表填写实际版本/账号/日期与结果。无账号/设备不填写通过。自动发布不在范围内。

## 6. 验收矩阵
|测试|步骤/预期|关联|
|---|---|---|
|T01时间边界|0/负数/NaN/越界拒绝；15秒接受、15.001拒绝|R01/R02|
|T02四档速度|同源四档，输出duration符合公式，音画同步，无静音意外|R02/R03|
|T03封面|首/中/末帧，末端不黑屏；封面和GIF相位对应|R03/R05|
|T04方向|横/竖/旋转MOV，角落文字和透明PNG不倒置、不漂移|R04|
|T05GIF|不等帧延迟、透明、多循环GIF；真实预览与导出一致|R04|
|T06原件保护|保存新照片后原资源不变，失败不新增半成品|R05|
|T07权限|拒绝/允许添加、有限访问、选择器取消；忙碌复位|R05|
|T08异常|iCloud离线、坏文件、存储不足、后台、快速切参数再关闭|全部|
|T09性能|1080p与4K15秒+多GIF测耗时/内存/发热；无证据不定性能承诺|R04|
|T10平台|1.5/3/5/10/15秒各在照片、小红书、抖音识别并播放|R06|

平台每条记录：设备/OS、应用版本、日期、输入格式/尺寸、源片段/速度/最终时长、声音、GIF、相册识别、选择页识别、发布预览、必要时仅本人可见发布结果及截图。不愿发布可只测预览，但不得称发布通过。失败时提供缩短至3秒重试的建议，不冒称该时长一定支持；保留15秒能力为实验性质。

## 7. 构建、签名与回滚
Mac安装Xcode及XcodeGen，在此目录执行：
```sh
xcodegen generate --spec project.yml
xcodebuild -project LivePhotoStudio.xcodeproj -scheme LivePhotoStudio -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```
仓库根.github/workflows/ios-build.yml会生成工程、编译并选可用iPhone模拟器跑tests。该配置尚须远端真实运行；私有仓库macOS额度依账号，不能承诺永久免费。推送代码/创建仓库/上传素材不属于默认本地操作。
真机安装：Mac打开生成工程，在Signing选择自己的Team与唯一Bundle ID，连接手机、信任并按需要开开发者模式。免费签名通常短期到期，无法承诺长期免维护。TestFlight走正式签名/上传流程；切勿提交证书私钥。
回滚：保留上一已通过构建与源版本；修改工程配置前备份。卸载可能清除本地草稿；相册原件不应受影响。只清理本应用生成的临时文件，不扫描删除其他文件。

## 7.5 验收运行手册（有 Mac 后按此顺序做，避免返工）

> 目的：把「我手上没有 Mac」这一段交接清楚。以下每条都写明**命令**和**预期看到什么**；
> 若预期不符，先停下修，不要继续往下测。

### 第 1 步：本机可跑的检查（Windows 也能做，已通过）
```sh
docker run --rm -v "<仓库>/LivePhotoStudio:/src" -w /src \
  registry-1.docker.io/library/swift:5.9 bash /src/Tests/run-linux-checks.sh
```
预期输出三行关键信息：`MANIFEST_CHECK_PASS`、`Executed 48 tests, with 0 failures`、
`ALL LINUX CHECKS PASSED`，退出码 `0`。
若这里就失败，**不要往下走**，先修好纯逻辑与清单问题。

### 第 2 步：生成工程（Mac）
```sh
cd LivePhotoStudio
brew install xcodegen
xcodegen generate --spec project.yml
ls -d LivePhotoStudio.xcodeproj
```
预期：命令成功且工程目录存在。若 xcodegen 报 schema 错误，改 `project.yml` 而不是手改工程。

### 第 3 步：无签名编译（Mac）
```sh
xcodebuild -project LivePhotoStudio.xcodeproj -scheme LivePhotoStudio \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build
```
预期：`BUILD SUCCEEDED`。
**这一步最可能暴露 Apple API 签名问题**（Linux 的语法解析查不出来）。
常见失败与处置：
- `No such module 'PhotosUI'`：部署目标低于 16，或 SDK 版本不匹配 → 检查 `deploymentTarget: iOS 17.0`。
- 类型不匹配（`CGFloat` / `Double`、`Angle`）：按报错行改具体表达式。
- `PHAssetCreationRequest` 相关：确认 `import Photos`。

### 第 4 步：模拟器测试（Mac）
```sh
xcrun simctl list devices available | grep iPhone
xcodebuild -project LivePhotoStudio.xcodeproj -scheme LivePhotoStudio \
  -destination 'platform=iOS Simulator,name=<上面看到的任一 iPhone>' \
  CODE_SIGNING_ALLOWED=NO test
```
预期：`TEST SUCCEEDED`。若测试目标链接失败，先解决 `LivePhotoStudioTests` 的依赖。

### 第 5 步：真机安装（iPhone 13 / iOS 17.4.1）
1. Xcode 打开工程 → Signing & Capabilities 选自己的 Team，把 Bundle ID 改成唯一值
   （例如 `com.<你的名字>.livephotostudio`）。
2. 数据线连接手机，手机上开启「开发者模式」并信任这台电脑。
3. 选择真机运行（⌘R）。首次运行需在「设置 → 通用 → VPN与设备管理」信任开发者证书。
4. 免费 Apple ID 签名的应用通常**7 天失效**，到期需重新连电脑安装；这不是程序缺陷。

### 第 6 步：真机功能验收（按顺序，每步留证）
1. 视频转实况：导入 20 秒视频 → 截取 3 秒 → 保存 → 相册出现「实况」标记 → 长按能播放。
2. 倍速：同一素材分别用 0.5×/1×/1.5×/2× 保存，确认**音画同步**且无静音意外。
3. 封面：把封面拖到首帧、中间、末帧，确认静止图与长按起点**不跳变、末帧不黑屏**。
4. 图文编辑：加文字 + PNG 贴纸 + GIF → 导出 → 长按确认**文字/贴纸/GIF 全程都在动**。
5. 方向：用横拍、竖拍、带旋转信息的视频各试一次，确认贴纸**不颠倒、不漂移**。
6. 原件保护：保存后回相册确认**原照片/原视频没有任何变化**。
7. 权限：先在设置里关掉相册权限，确认 App 给出可读提示且不会卡死。

### 第 7 步：平台识别（唯一不能靠代码自证的一步）
把导出的实况照片分别上传小红书、抖音，记录：设备/系统、App 版本、日期、
源片段与倍速、最终时长、是否有声音、是否有 GIF，以及**平台是否显示为实况/Live**。
建议先测 3 秒，再测 10 秒、15 秒。失败时先缩短到 3 秒重试，并如实记录，
**不要因为 3 秒成功就宣称 15 秒也支持**。

### 第 8 步：更新记录
把上述每步的**命令、版本、退出码、截图/录屏**写进 `VALIDATION.md` 的正式测试记录，
并把 `REQUIREMENTS_TRACE.md` 中对应行的状态从“待真机/待平台”改成“已测”。

## 8. 缺陷等级与完成定义
P0：原件损坏/隐私泄漏/不可恢复数据丢失；立即停止发布。
P1：无法编译、无法导入/保存、核心导出错误、崩溃/卡死、最终超限；修复回归后才能交付。
P2：性能、字号/操作细节、非核心视觉差异；记录影响和可接受绕行。
“完成”要求G2–G6证据齐全或明确收窄为开发包交付，不能将外部测试未完成隐藏。当前状态见VALIDATION.md，尚未达到最终App验收。
