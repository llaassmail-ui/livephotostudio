# 新手安装说明（没有 Mac，用 GitHub 免费云端 Mac）

> 这份说明是给**不写代码的人**看的。照着从上往下做即可，不需要安装 Xcode。
> 全程不涉及付费开发者账号，但请先读下面「必须先知道的三件事」。

## 必须先知道的三件事

1. **云端编译出来的安装包本身不能直接装到 iPhone。**
   GitHub 的 Mac 只能把代码编译成「未签名的安装包」。iPhone 只接受**用你自己的
   Apple ID 签名过**的 App。所以还需要在你自己的 Windows 电脑上做一次签名（第 6 步）。
2. **免费 Apple ID 签名的 App 约 7 天后失效。**
   失效后 App 打不开（点开闪退），需要重新签名安装一次。相册里已保存的照片不受影响。
3. **签名工具会要求你输入自己的 Apple ID 密码。**
   请只在你自己电脑上、在可信工具里输入。**不要**把账号密码发给任何人（包括我）。

---

## 第 1 步：注册 GitHub 账号
浏览器打开 `https://github.com` → Sign up → 用邮箱注册并完成验证。
（已有账号可跳过。）

## 第 2 步：新建一个仓库
1. 右上角 `+` → New repository。
2. 名称随意，例如 `livephotostudio`。
3. 可见性：
   - 选 **Public**：Actions 运行时长免费且不限，最省事。
   - 选 **Private**：代码不公开，但 macOS 构建会按 10 倍扣减免费额度，
     额度取决于账号计划，具体以 GitHub 页面显示为准。
4. 勾选 `Add a README file`，点 Create repository。

## 第 3 步：把工程文件上传到仓库
最简单的方式是网页上传：
1. 进入刚建好的仓库，点 `Add file` → `Upload files`。
2. 把本项目里的 **`.github` 文件夹**和 **`LivePhotoStudio` 文件夹**一起拖进去
   （`.github` 里的 `workflows/ios-build.yml` 是自动构建脚本，必须有）。
3. 在下方 Commit 信息里写 `first upload`，点 `Commit changes`。

> 注意：`.github` 是隐藏文件夹，Windows 资源管理器需要开启「显示隐藏的文件」才能看到。
> 如果网页上传漏掉了它，自动构建不会触发。

## 第 3.5 步（可选）：改了代码后重新打包上传
如果你之后修改了任何文件，请先重新生成上传包，避免传上去的是旧版本：
```sh
python LivePhotoStudio/Tests/make-upload-zip.py
python LivePhotoStudio/Tests/check-upload-zip.py
```
第二条命令应显示 `UPLOAD_ZIP_CHECK_PASS`；若显示 `FAIL`，按提示重新生成即可。

## 第 4 步：手动开始一次云端构建
1. 仓库顶部点 `Actions`。
2. 左侧选择 **iOS Build and Tests**。
3. 右侧点 `Run workflow` → 分支选 `main` → 再点绿色 `Run workflow`。
4. 出现两行任务：
   - `linux-checks`：约 1～2 分钟，检查逻辑与语法。
   - `build`：约 10～20 分钟，编译、打包、跑模拟器测试。
5. 两行都变成绿色对勾才算成功。若 `build` 是红叉：
   点进去看日志，把**报错那几行**复制下来发我，我据此修改代码。

## 第 5 步：下载安装包
1. 点进绿色的 `build` 任务，页面底部 `Artifacts` 区域。
2. 下载 **LivePhotoStudio-unsigned-ipa**（会得到一个 zip）。
3. 解压后里面是 `LivePhotoStudio-unsigned.ipa`。

> 这个包**未签名**，直接双击或拖进 iPhone 是装不上的，必须做第 6 步。

## 第 6 步：在 Windows 上用 Apple ID 签名并安装
这里用常见的免费工具 Sideloadly（也可用 AltStore，流程类似）：
1. 电脑打开 `https://sideloadly.io` 下载并安装。安装时若杀毒软件报警，
   属于这类工具常见误报，请自行确认来源可信后再决定是否继续。
2. 用数据线把 iPhone 13 连到电脑，手机上点「信任此电脑」。
3. 打开 Sideloadly：
   - `IPA file` 选择第 5 步解压出来的 `LivePhotoStudio-unsigned.ipa`。
   - `Apple ID` 填你自己的 Apple ID 邮箱。
   - 点 `Start`，按提示输入密码（仅在本地工具中使用）。
4. 安装完成后，手机上还需要两步设置：
   - `设置 → 隐私与安全性 → 开发者模式` 打开（iOS 17 必须开，否则闪退），
     打开后手机会要求重启。
   - `设置 → 通用 → VPN 与设备管理` → 找到你的 Apple ID → 点「信任」。
5. 回到桌面，图标出现即可打开。

## 第 7 步：按功能清单验收
打开 App 后按 `DEVELOPER_GUIDE.md` 的「7.5 验收运行手册」第 6 步逐条测：
视频转实况 → 倍速 → 封面 → 加文字/贴纸/GIF → 方向 → 原件是否被改 → 权限。
最后按第 7 步把导出的实况照片上传小红书、抖音，记录平台是否识别为实况。

## 常见问题

| 现象 | 原因与处理 |
|---|---|
| Actions 页面没有构建记录 | `.github/workflows/ios-build.yml` 没上传成功；或用网页上传时漏了隐藏文件夹 |
| `build` 红叉，日志报 `No such module` | 部署目标或 SDK 不匹配；把报错行发我 |
| `build` 红叉，日志报签名相关 | 脚本已用 `CODE_SIGNING_ALLOWED=NO`；若仍报错请贴日志 |
| Artifacts 里没有 ipa | 「Package unsigned IPA」这步失败，日志会列出找到的 `.app` 路径 |
| 手机装上了但点开闪退 | 没开「开发者模式」，或证书未信任 |
| 用了 7 天后打不开 | 免费签名到期，重新做第 6 步即可 |
| 相册里保存后长按不动 | 该实况照片可能只存成了静态图；App 会提示是否确认为实况 |

## 这份说明没有覆盖的内容
- 上架 App Store（需要付费开发者账号与审核）。
- 自动发布到小红书/抖音（本工程只做到“导出到相册”，发布由你手动操作）。
- 我已经在本机验证过的部分见 `VALIDATION.md`；**云端 Mac 编译与真机安装这两步
  我无法在这里执行**，需要你按上面步骤操作，出问题把日志发我。
