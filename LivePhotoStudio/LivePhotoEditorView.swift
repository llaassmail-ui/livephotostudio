import SwiftUI
import AVKit
import PhotosUI
import UniformTypeIdentifiers
import ImageIO

struct LivePhotoEditorView: View {
    let videoURL: URL
    var body: some View { StudioEditorView(videoURL: videoURL, title: "编辑实况照片") }
}

/// Keep shared editor UI in an existing target source file; no project edit is required.
private struct StudioLayer: Identifiable {
    let id = UUID()
    var content: OverlayLayerItem.Content
    var center = CGPoint(x: 0.5, y: 0.5)
    var size = CGSize(width: 0.4, height: 0.2)
    var rotation: CGFloat = 0
    var overlay: OverlayLayerItem {
        let renderedContent: OverlayLayerItem.Content
        if case .text(let text, let font, let color) = content {
            renderedContent = .text(text, font: font.withSize(OverlayTextMetrics.outputFontSize(base: Double(font.pointSize), normalizedWidth: Double(size.width))), color: color)
        } else { renderedContent = content }
        return OverlayLayerItem(content: renderedContent, normalizedCenter: center, normalizedSize: size, rotation: rotation)
    }
}

struct StudioEditorView: View {
    let videoURL: URL
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var duration = 0.0
    @State private var renderSize = CGSize(width: 1080, height: 1920)
    @State private var sourceCover: UIImage?
    @State private var start = 0.0
    @State private var length = 1.0
    @State private var speed = 1.0
    @State private var still = 0.0
    @State private var muted = false
    @State private var layers: [StudioLayer] = []
    @State private var selected: UUID?
    @State private var text = ""
    @State private var textDialog = false
    @State private var photoItem: PhotosPickerItem?
    @State private var fileImporter = false
    @State private var busy = false
    @State private var loading = true
    @State private var message: String?
    @State private var composedURL: URL?
    @State private var composedCover: UIImage?
    @State private var composedCoverTime: Double?
    @State private var player: AVPlayer?
    @State private var preview = false
    @State private var revision = 0
    @State private var composedRevision = -1
    @State private var operation = UUID()
    @State private var coverToken = UUID()
    private var outputDuration: Double { length / speed }
    /// Slider bounds come from TimingBounds so the UI can never offer a selection the
    /// engine would reject at export time. Falls back to conservative values while the
    /// source duration is still unknown.
    private var bounds: TimingBounds? { try? TimingBounds(sourceDuration: duration, speed: speed) }
    private var maxLength: Double {
        bounds.map { $0.maxLength(from: start) } ?? max(0.01, min(duration - start, 15 * speed))
    }
    private var coverLimit: Double {
        bounds.flatMap { try? $0.maxCover(for: length) } ?? max(0.001, outputDuration - 1.0 / 30)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if loading { ProgressView("读取媒体…") }
                canvas
                Text(preview ? "合成预览：与导出完全相同的画面和时间轴" : "布局编辑：点选图层，单指拖动，双指缩放及旋转")
                    .font(.caption).foregroundStyle(.secondary)
                if selected != nil {
                    HStack {
                        Button("删除所选图层", role: .destructive) { layers.removeAll { $0.id == selected }; selected = nil; invalidate() }
                        Spacer()
                        Button("取消选择") { selected = nil }
                    }
                }
                HStack {
                    Button { text = ""; textDialog = true } label: { Label("文字", systemImage: "textformat") }
                    PhotosPicker(selection: $photoItem, matching: .images, preferredItemEncoding: .current) {
                        Label("图片/GIF", systemImage: "photo")
                    }
                    Button { fileImporter = true } label: { Label("文件", systemImage: "folder") }
                }.buttonStyle(.bordered)
                timingControls
                HStack {
                    Button(preview ? "返回编辑" : "生成预览") {
                        if preview { player?.pause(); preview = false }
                        else { compose(save: false) }
                    }.buttonStyle(.bordered)
                    Button("导出到照片") { compose(save: true) }.buttonStyle(.borderedProminent)
                }.disabled(loading || duration <= 0)
                Text("预览生成后可直接保存；修改任意参数或图层会使旧预览失效。GIF 按原始帧延迟循环。")
                    .font(.caption).foregroundStyle(.secondary)
                if busy { ProgressView("正在合成 / 保存，请稍候…") }
            }.padding()
        }
        .disabled(busy)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() }.disabled(busy) }
        }
        .interactiveDismissDisabled(busy)
        .task { await loadMedia() }
        .onDisappear { operation = UUID(); player?.pause(); cleanupPreview() }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                busy = true
                defer { busy = false; photoItem = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw uiError("无法读取图片。") }
                    try addImage(data)
                } catch { message = error.localizedDescription }
            }
        }
        .fileImporter(isPresented: $fileImporter, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                guard (values.fileSize ?? 0) <= 30_000_000 else { throw uiError("图片/GIF 文件不可超过 30 MB。") }
                try addImage(Data(contentsOf: url))
            } catch {
                if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
            }
        }
        .alert("添加文字", isPresented: $textDialog) {
            TextField("输入文字", text: $text)
            Button("取消", role: .cancel) {}
            Button("添加") { addText() }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private var canvas: some View {
        GeometryReader { geometry in
            let bounds = geometry.size
            ZStack {
                Color.black
                if preview, let player {
                    VideoPlayer(player: player)
                } else {
                    if let sourceCover { Image(uiImage: sourceCover).resizable().scaledToFit() }
                    ForEach($layers) { $layer in
                        StudioLayerView(layer: $layer, canvas: bounds, renderSize: renderSize, selected: selected == layer.id,
                                        select: { selected = layer.id }, changed: { invalidate() })
                    }
                }
            }.coordinateSpace(name: "studioCanvas").clipped()
        }
        .aspectRatio(renderSize.width / renderSize.height, contentMode: .fit)
        .frame(maxHeight: 440)
        .background(.black)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("视频画布")
    }

    private var timingControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("播放速度")
                Picker("倍速", selection: $speed) {
                    Text("0.5×").tag(0.5); Text("1×").tag(1.0); Text("1.5×").tag(1.5); Text("2×").tag(2.0)
                }.pickerStyle(.segmented)
            }
            .onChange(of: speed) { _, _ in
                // Speed changes the output→source mapping (source = start + still * speed),
                // so the canvas cover frame is now stale and must be re-extracted.
                normalizeTiming()
                refreshCover()
            }
            Text(String(format: "源起点 %.2f 秒", start))
            Slider(value: $start, in: 0...max(0.001, duration - 0.05), onEditingChanged: { editing in if !editing { refreshCover() } })
                .onChange(of: start) { _, _ in normalizeTiming() }
            Text(String(format: "源片段 %.2f 秒 → 输出 %.2f / 15 秒", length, outputDuration))
            Slider(value: $length, in: min(0.05, maxLength)...maxLength, onEditingChanged: { editing in if !editing { refreshCover() } })
                .onChange(of: length) { _, _ in normalizeTiming() }
            Text(String(format: "封面位置：输出时间轴 %.2f 秒", still))
            Slider(value: $still, in: 0...coverLimit, onEditingChanged: { editing in if !editing { refreshCover() } })
                .onChange(of: still) { _, _ in invalidate() }
            Toggle("静音", isOn: $muted).onChange(of: muted) { _, _ in invalidate() }
        }.font(.subheadline)
    }

    @MainActor private func loadMedia() async {
        do {
            let asset = AVURLAsset(url: videoURL)
            let assetDuration = try await asset.load(.duration).seconds
            guard assetDuration.isFinite, assetDuration > 0.05,
                  let track = try await asset.loadTracks(withMediaType: .video).first else { throw uiError("素材没有可编辑的视频轨道。") }
            let natural = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let rect = CGRect(origin: .zero, size: natural).applying(transform)
            guard rect.width > 0, rect.height > 0 else { throw uiError("素材尺寸无效。") }
            renderSize = CGSize(width: abs(rect.width), height: abs(rect.height))
            duration = assetDuration; length = min(assetDuration, 15); loading = false
            refreshCover()
        } catch { loading = false; message = error.localizedDescription }
    }
    private func normalizeTiming() {
        start = min(max(0, start), max(0, duration - 0.05))
        length = min(max(0.01, length), maxLength)
        still = min(still, coverLimit)
        invalidate()
    }
    private func refreshCover() {
        // Capture the exact request this frame belongs to. Re-reading @State after the
        // await would compare against newer slider values and show a mismatched cover.
        let seconds = start + still * speed
        let url = videoURL
        let token = UUID()
        coverToken = token
        Task {
            let image: UIImage? = await Task.detached(priority: .userInitiated) {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1440, height: 1440)
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                guard let frame = try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil) else { return nil }
                return UIImage(cgImage: frame)
            }.value
            guard coverToken == token else { return }
            sourceCover = image
        }
    }
    private func addText() {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let font = UIFont.boldSystemFont(ofSize: renderSize.width * 0.055)
        let layer = StudioLayer(content: .text(String(value.prefix(160)), font: font, color: .white), size: CGSize(width: 0.8, height: 0.22))
        layers.append(layer); selected = layer.id; invalidate()
    }
    private func addImage(_ data: Data) throws {
        guard data.count <= 30_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw uiError("无法解码图片/GIF，或文件超过 30 MB。") }
        let type = CGImageSourceGetType(source) as String?
        let image = UIImage(data: data) ?? UIImage(cgImage: frame)
        let content: OverlayLayerItem.Content
        let ratio: CGFloat
        if type == UTType.gif.identifier {
            content = .gif(data)
            ratio = CGFloat(frame.height) / CGFloat(frame.width)
        } else {
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }
            content = .image(upright)
            ratio = upright.size.height / upright.size.width
        }
        let width = min(0.5, 0.5 * renderSize.height / (renderSize.width * ratio))
        let size = (try? OverlayLayout.normalizedSize(aspect: Double(ratio), canvas: renderSize))
            ?? CGSize(width: width, height: width * renderSize.width * ratio / renderSize.height)
        let layer = StudioLayer(content: content, size: size)
        layers.append(layer); selected = layer.id; invalidate()
    }
    private func invalidate() {
        revision += 1; player?.pause(); preview = false
    }
    private func cleanupPreview() {
        player = nil
        if let composedURL { try? FileManager.default.removeItem(at: composedURL) }
        composedURL = nil; composedCover = nil; composedCoverTime = nil; composedRevision = -1
    }
    private func compose(save: Bool) {
        guard duration > 0, !busy else { return }
        player?.pause(); selected = nil
        if composedRevision == revision, let composedURL, let composedCover {
            if save { saveResult(image: composedCover, url: composedURL, coverTime: composedCoverTime ?? still) }
            else { preview = true; player?.seek(to: .zero); player?.play() }
            return
        }
        busy = true
        cleanupPreview()
        let token = UUID(); operation = token
        let capturedRevision = revision
        LivePhotoComposer.compose(videoURL: videoURL,
                                  timeRange: CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), duration: CMTime(seconds: length, preferredTimescale: 600)),
                                  stillImageTime: still, muteAudio: muted, playbackSpeed: Float(speed), overlays: layers.map(\.overlay)) { result in
            guard operation == token else {
                if case .success(let value) = result { try? FileManager.default.removeItem(at: value.videoURL) }
                return
            }
            busy = false
            switch result {
            case .success(let value):
                composedURL = value.videoURL; composedCover = value.image
                composedCoverTime = value.coverTime; composedRevision = capturedRevision
                player = AVPlayer(url: value.videoURL)
                if save { saveResult(image: value.image, url: value.videoURL, coverTime: value.coverTime) }
                else { preview = true; player?.play() }
            case .failure(let error): message = error.localizedDescription
            }
        }
    }
    private func saveResult(image: UIImage, url: URL, coverTime: Double) {
        busy = true
        LivePhotoMetadataBuilder.buildAndSaveLivePhoto(image: image, videoURL: url, stillImageTime: coverTime) { result in
            busy = false
            switch result {
            case .success(let outcome): message = outcome.message
            case .failure(let error): message = "保存失败：\(error.localizedDescription)\n若未授予权限，请到系统设置 → 隐私与安全性 → 照片中允许本 App 添加照片。"
            }
        }
    }
    private func uiError(_ text: String) -> Error { NSError(domain: "StudioEditor", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
}

private struct StudioLayerView: View {
    @Binding var layer: StudioLayer
    let canvas: CGSize
    let renderSize: CGSize
    let selected: Bool
    let select: () -> Void
    let changed: () -> Void
    @State private var dragOrigin: CGPoint?
    @State private var scaleOrigin: CGSize?
    @State private var rotationOrigin: CGFloat?
    var body: some View {
        content
            .frame(width: canvas.width * layer.size.width, height: canvas.height * layer.size.height)
            .overlay { Rectangle().stroke(selected ? Color.orange : Color.clear, style: StrokeStyle(lineWidth: 2, dash: [5])) }
            .contentShape(Rectangle())
            .rotationEffect(.radians(Double(layer.rotation)))
            .position(x: canvas.width * layer.center.x, y: canvas.height * layer.center.y)
            .onTapGesture(perform: select)
            .gesture(DragGesture(coordinateSpace: .named("studioCanvas")).onChanged { value in
                select()
                if dragOrigin == nil { dragOrigin = layer.center }
                let origin = dragOrigin ?? layer.center
                layer.center = CGPoint(x: min(1, max(0, origin.x + value.translation.width / max(canvas.width, 1))), y: min(1, max(0, origin.y + value.translation.height / max(canvas.height, 1))))
                changed()
            }.onEnded { _ in dragOrigin = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                select()
                if scaleOrigin == nil { scaleOrigin = layer.size }
                let origin = scaleOrigin ?? layer.size
                let factor = min(2 / max(origin.width, origin.height), max(0.04 / min(origin.width, origin.height), value.magnification))
                layer.size = CGSize(width: origin.width * factor, height: origin.height * factor)
                changed()
            }.onEnded { _ in scaleOrigin = nil })
            .simultaneousGesture(RotateGesture().onChanged { value in
                select()
                if rotationOrigin == nil { rotationOrigin = layer.rotation }
                layer.rotation = (rotationOrigin ?? 0) + CGFloat(value.rotation.radians)
                changed()
            }.onEnded { _ in rotationOrigin = nil })
    }
    @ViewBuilder private var content: some View {
        switch layer.content {
        case .text(let text, let font, let color):
            Text(text).font(.system(size: OverlayTextMetrics.previewFontSize(base: Double(font.pointSize), normalizedWidth: Double(layer.size.width), canvasWidth: Double(canvas.width), renderWidth: Double(renderSize.width)), weight: .bold))
                .foregroundStyle(Color(uiColor: color)).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .image(let image): Image(uiImage: image).resizable().scaledToFit()
        case .gif(let data):
            if let source = CGImageSourceCreateWithData(data as CFData, nil), let first = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                Image(uiImage: UIImage(cgImage: first)).resizable().scaledToFit()
            }
        }
    }
}
