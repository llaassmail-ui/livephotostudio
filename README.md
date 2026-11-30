# 实况工坊 LivePhoto Studio

在你的 iPhone 13（iOS 17.4.1）上，把视频做成实况照片，并给实况照片加文字、贴纸和 GIF，
导出后可在小红书 / 抖音发布。

## 我没写过代码，怎么装到手机上？
请直接看 [LivePhotoStudio/INSTALL_GUIDE.md](LivePhotoStudio/INSTALL_GUIDE.md)，
按步骤做即可（不需要 Mac，用本仓库自带的云端 Mac 构建）。

简要流程：上传本仓库 → GitHub Actions 自动构建 → 下载安装包 →
在 Windows 上用 Apple ID 签名安装。

## 目前真实状态
- 已完成：本地可验证的逻辑（48 个自动化测试真实通过）、语法检查、工程配置、
  测试代码与文档。
- **未完成**：云端 Mac 实际构建、iPhone 真机安装与功能验收、
  小红书 / 抖音是否识别为实况照片。
  这三项必须由你在真实环境执行，仓库里不会假装它们已经通过。
- 详细证据与待验证清单见 [LivePhotoStudio/VALIDATION.md](LivePhotoStudio/VALIDATION.md)。
- 每个功能在哪个文件、验证到什么程度见
  [LivePhotoStudio/REQUIREMENTS_TRACE.md](LivePhotoStudio/REQUIREMENTS_TRACE.md)。

## 文档索引
| 文件 | 用途 |
|---|---|
| [INSTALL_GUIDE.md](LivePhotoStudio/INSTALL_GUIDE.md) | 新手安装说明（从注册账号到装到手机） |
| [DEVELOPER_GUIDE.md](LivePhotoStudio/DEVELOPER_GUIDE.md) | 开发规范、红线、验收手册 |
| [VALIDATION.md](LivePhotoStudio/VALIDATION.md) | 验证记录：什么已验证、什么还没 |
| [REQUIREMENTS_TRACE.md](LivePhotoStudio/REQUIREMENTS_TRACE.md) | 需求追溯表（防返工） |

## 一句话设计说明
视频转实况与实况编辑共用一套合成引擎：先把文字/图片/GIF 逐帧渲染进视频，
再由封装引擎把「静态封面 + 短视频」按实况照片的配对规则写入相册。
