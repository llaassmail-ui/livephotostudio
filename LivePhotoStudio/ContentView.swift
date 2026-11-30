import SwiftUI

struct ContentView: View {
    private struct ImportedMedia: Identifiable {
        let id = UUID()
        let url: URL
        let isLivePhoto: Bool
    }
    @State private var pickerMode: ZLPhotoPickerWrapper.PickMode = .videoOnly
    @State private var showPicker = false
    @State private var imported: ImportedMedia?
    @State private var pending: ImportedMedia?
    @State private var message: String?
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "livephoto").font(.system(size: 64)).foregroundStyle(.orange)
                Text("LivePhoto Studio").font(.largeTitle.bold())
                Text("视频与实况照片 · 原生动态编辑").foregroundStyle(.secondary)
                Button { open(.videoOnly) } label: { Label("导入视频", systemImage: "film").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                Button { open(.livePhotoOnly) } label: { Label("导入实况照片", systemImage: "livephoto").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                Text("添加文字、图片与 GIF；拖动、缩放、旋转图层。最终动态时长不超过 15 秒（包含倍速）。\n导入视频无需授权整个图库；导入实况照片或保存时，系统会请求相册访问。")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(28)
            .sheet(isPresented: $showPicker, onDismiss: {
                if let pending {
                    // Replace the previous import only here, never on editor dismissal.
                    if let old = imported?.url, old != pending.url { try? FileManager.default.removeItem(at: old) }
                    imported = pending
                    self.pending = nil
                }
            }) {
                ZLPhotoPickerWrapper(mode: pickerMode) { result in
                    switch result {
                    case .success(let url): if let url { pending = ImportedMedia(url: url, isLivePhoto: pickerMode == .livePhotoOnly) }
                    case .failure(let error): message = error.localizedDescription
                    }
                    showPicker = false
                }
            }
            .fullScreenCover(item: $imported) { media in
                NavigationStack {
                    if media.isLivePhoto { LivePhotoEditorView(videoURL: media.url) }
                    else { VideoToLiveView(videoURL: media.url) }
                }
                // Ownership: the imported temp file is deleted only when a different import
                // replaces it or at next launch. Deleting on dismissal could race a still-running
                // background export/upload that is reading this file.
            }
            .alert("导入失败", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("确定", role: .cancel) {}
            } message: { Text(message ?? "") }
            .task { sweepStaleImports() }
        }
    }
    /// Removes picker copies left behind by earlier launches. Only files this app created
    /// in its own temporary directory are considered; nothing in Photos is touched.
    private func sweepStaleImports() {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(at: manager.temporaryDirectory, includingPropertiesForKeys: nil) else { return }
        for url in entries where url.lastPathComponent.hasPrefix("import-") || url.lastPathComponent.hasPrefix("live-import-") {
            if url != imported?.url { try? manager.removeItem(at: url) }
        }
    }
    private func open(_ mode: ZLPhotoPickerWrapper.PickMode) {
        switch mode {
        case .videoOnly:
            pickerMode = mode
            showPicker = true
            return
        case .livePhotoOnly:
            break
        }
        // Ask for read access first: without it the picker cannot report the asset
        // identifier and the first Live Photo import degrades to "video only".
        ZLPhotoPickerWrapper.prepareLivePhotoAccess { granted in
            pickerMode = mode
            showPicker = true
            if granted == false {
                message = "未获得「照片」读取权限：实况照片第一次导入只能拿到视频。请到 设置 → 隐私与安全性 → 照片 允许本 App 访问后重试。"
            }
        }
    }
}
