import SwiftUI
import AVKit
import PhotosUI
import UniformTypeIdentifiers
import ImageIO

@MainActor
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
    var arcSpan: CGFloat = 0
    var orbitRadius: CGFloat = 0
    var orbitTurns: Double = 1
    var trajectory: [TrajectoryPoint] = []
    // Recording is an authoring action; playback requires this explicit opt-in.
    var motionEnabled = false
    var overlay: OverlayLayerItem {
        let renderedContent: OverlayLayerItem.Content
        if case .text(let text, let font, let color) = content {
            renderedContent = .text(text, font: font.withSize(OverlayTextMetrics.outputFontSize(base: Double(font.pointSize), normalizedWidth: Double(size.width))), color: color)
        } else { renderedContent = content }
        return OverlayLayerItem(content: renderedContent, normalizedCenter: center,
                                normalizedSize: size, rotation: rotation,
                                arcSpan: arcSpan, orbitRadius: motionEnabled ? orbitRadius : 0, orbitTurns: orbitTurns,
                                trajectory: motionEnabled ? trajectory : [])
    }
}

@MainActor
struct StudioEditorView: View {
    let videoURL: URL
    let title: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var livePreview = LivePreviewController()
    @State private var sourcePlayhead = 0.0
    @State private var duration = 0.0
    @State private var renderSize = CGSize(width: 1080, height: 1920)
    @State private var sourceCover: UIImage?
    @State private var start = 0.0
    @State private var length = 1.0
    @State private var speed = 1.0
    @State private var still = 0.0
    @State private var muted = false
    @State private var recordingTrajectory = false
    @State private var occlusion = false
    @State private var layers: [StudioLayer] = []
    @State private var selected: UUID?
    @State private var textDraft = ""
    @State private var editingLayer: UUID?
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
        VStack(spacing: 10) {
            if loading { ProgressView("读取媒体…") }
            // Pinned on purpose: settings scroll beneath the picture so the frame being
            // adjusted never disappears.
            canvas
            Text(preview ? "合成预览：与导出完全相同的画面和时间轴" : "点画面上的 ▶ 播放；拖动缩略帧换起点，拖动播放指针看画面对应帧。导出的实况照片在相册中需长按才播放动画。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            ScrollView {
                VStack(spacing: 18) {
                if let id = selected, let layer = layers.first(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            if case .text = layer.content {
                                Button("编辑文字") { commitEditing(target: id, current: layer) }
                                    .buttonStyle(.bordered)
                            }
                            Button("删除", role: .destructive) {
                                layers.removeAll { $0.id == id }
                                selected = nil
                                invalidate()
                            }.buttonStyle(.bordered)
                            Spacer()
                            Button("取消选择") { selected = nil }.buttonStyle(.bordered)
                        }
                        Text("编辑文字=改内容与样式；删除=移除这一层；上移/下移=决定叠放顺序；复制=做重影或多行。")
                            .font(.caption2).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Button { moveLayer(id: id, up: true) } label: {
                                Image(systemName: "arrow.up.square")
                            }.buttonStyle(.bordered)
                            Button { moveLayer(id: id, up: false) } label: {
                                Image(systemName: "arrow.down.square")
                            }.buttonStyle(.bordered)
                            Button { duplicateLayer(id: id) } label: {
                                Image(systemName: "plus.square.on.square")
                            }.buttonStyle(.bordered)
                            Spacer()
                        }
                        // Dragging on a small canvas is fiddly, so every property also has a
                        // precise control. This is the dependable path on a phone.
                        Text("微调 · 下面的滑块都是精调，也可以直接在画面上拖动元素")
                            .font(.caption2).foregroundStyle(.secondary)
                        layerSliders(id: id)
                        if textFont(of: id) != nil {
                            Divider()
                            Text("文字样式 · 色块改颜色，滑块改字号，开关切换加粗")
                                .font(.caption2).foregroundStyle(.secondary)
                            HStack(spacing: 10) {
                                ForEach(presetColors.indices, id: \.self) { index in
                                    Circle()
                                        .fill(Color(uiColor: presetColors[index]))
                                        .frame(width: 26, height: 26)
                                        .overlay(Circle().stroke(Color.primary.opacity(0.35), lineWidth: 1))
                                        .onTapGesture { setTextColor(presetColors[index], id: id) }
                                }
                                Spacer()
                            }
                            if let fontSize = textFont(of: id)?.pointSize {
                                Slider(value: Binding(
                                    get: { Double(fontSize) },
                                    set: { setTextFontSize(CGFloat($0), id: id) }
                                ), in: 8...max(14, Double(renderSize.width) * 0.15)) { Text(String(format: "字号 %.0f · 导出像素大小（预览按比例缩放）", Double(fontSize))) }
                                .font(.caption)
                            }
                            Toggle("加粗", isOn: Binding(
                                get: { textIsBold(of: id) },
                                set: { _ in toggleBold(id: id) }
                            )).font(.caption)
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                if layers.count > 1 {
                    Menu("选择图层（共 \(layers.count) 个）") {
                        ForEach(Array(layers.enumerated()), id: \.element.id) { index, item in
                            Button("图层 \(index + 1)" + layerKind(item)) { selected = item.id }
                        }
                    }
                }
                HStack {
                    Button { textDraft = ""; editingLayer = nil; textDialog = true } label: { Label("文字", systemImage: "textformat") }
                    PhotosPicker(selection: $photoItem, matching: .images, preferredItemEncoding: .current) {
                        Label("图片/GIF", systemImage: "photo")
                    }
                    Button { fileImporter = true } label: { Label("文件", systemImage: "folder") }
                    if layers.isEmpty == false {
                        Button(role: .destructive) {
                            layers.removeAll()
                            selected = nil
                            invalidate()
                        } label: { Label("清空", systemImage: "trash") }
                    }
                }.buttonStyle(.bordered)
                Text("文字=加文字图层；图片/GIF=从相库选择；文件=从「文件」App 导入；清空=删掉所有图层。")
                    .font(.caption2).foregroundStyle(.secondary)
                timingControls
                HStack {
                    Button(preview ? "返回编辑" : "生成预览") {
                        if preview { player?.pause(); preview = false }
                        else { compose(save: false) }
                    }.buttonStyle(.bordered)
                    Button("导出到照片") { compose(save: true) }.buttonStyle(.borderedProminent)
                }.disabled(loading || duration <= 0)
                Text("「生成预览」= 合成后先播放核对；「导出到照片」= 存成实况并显示自检时长。改参数或图层会让旧预览失效。")
                    .font(.caption).foregroundStyle(.secondary)
                if busy { ProgressView("正在合成 / 保存，请稍候…") }
                }.padding(.vertical)
            }
        }
        .disabled(busy)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() }.disabled(busy) }
        }
        .interactiveDismissDisabled(busy)
        .task { await loadMedia() }
        .onDisappear { operation = UUID(); coverToken = UUID(); livePreview.clear(); player?.pause(); cleanupPreview() }
        .onChange(of: livePreview.sourceTime) { _, value in sourcePlayhead = value }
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
        .alert(editingLayer == nil ? "添加文字" : "编辑文字", isPresented: $textDialog) {
            TextField("输入文字", text: $textDraft)
            Button("取消", role: .cancel) { editingLayer = nil }
            Button("确定") { applyTextDraft() }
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
                    LivePreviewSurface(player: livePreview.player)
                        .allowsHitTesting(false)
                    ForEach($layers) { $layer in
                        StudioLayerView(layer: $layer, canvas: bounds, renderSize: renderSize,
                                        playbackTime: max(0, (sourcePlayhead - start) / speed),
                                        orbitDuration: max(0.001, outputDuration),
                                        recordingTrajectory: recordingTrajectory && selected == layer.id,
                                        onRecordTrajectory: { recordTrajectoryPoint(for: layer.id) },
                                        selected: selected == layer.id,
                                        select: { selected = layer.id }, changed: { invalidate() })
                    }
                }
                // Controls belong on the picture, not buried in the list below it.
                if !preview {
                    VStack {
                        Spacer()
                        HStack(spacing: 10) {
                            Button { livePreview.toggle() } label: {
                                Image(systemName: livePreview.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 42))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.45))
                            }
                            .buttonStyle(.plain)
                            Text(muted ? "静音" : "有声")
                                .font(.caption).bold()
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(muted ? Color.orange.opacity(0.9) : Color.black.opacity(0.5))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                            Spacer()
                        }
                        .padding(12)
                    }
                }
            }.coordinateSpace(name: "studioCanvas").clipped()
        }
        .aspectRatio(renderSize.width / renderSize.height, contentMode: .fit)
        .frame(maxHeight: 380)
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
            Text("倍速改变成片的播放速度：0.5× 变慢且时长翻倍，2× 变快且时长减半。")
                .font(.caption2).foregroundStyle(.secondary)
            .onChange(of: speed) { _, _ in
                // Speed changes the output→source mapping (source = start + still * speed),
                // so the canvas cover frame is now stale and must be re-extracted.
                normalizeTiming()
                refreshCover()
            }
            TimelineTrimView(videoURL: videoURL, totalDuration: duration,
                             start: $start, length: $length, playhead: $sourcePlayhead,
                             playbackSpeed: speed,
                             onScrub: { seconds in
                                 player?.pause(); preview = false
                                 livePreview.seek(seconds)
                             },
                             onTrimChanged: { normalizeTiming() })
            Text("拖左右两个把手改开始/结束；拖白色指针可逐帧看画面，「将当前帧设为封面」把指针这一帧当封面。")
                .font(.caption2).foregroundStyle(.secondary)
            HStack {
                Button {
                    player?.pause(); preview = false
                    livePreview.toggle()
                } label: {
                    Label(livePreview.isPlaying ? "暂停" : "播放",
                          systemImage: livePreview.isPlaying ? "pause.fill" : "play.fill")
                }.buttonStyle(.bordered)
                Spacer()
                Button("将当前帧设为封面") {
                    still = min(max(0, (sourcePlayhead - start) / speed), coverLimit)
                    invalidate()
                }.buttonStyle(.bordered)
            }
            Text(String(format: "输出 %.2f / 15 秒 · 封面 %.2f 秒（上限 15 秒按倍速折算）", outputDuration, still))
            Toggle("静音", isOn: $muted).onChange(of: muted) { _, _ in
                invalidate(); updateLivePreview()
            }
            Text("静音关 = 成片保留声音。预览是否出声与手机侧边静音开关无关。")
                .font(.caption2).foregroundStyle(.secondary)
            Toggle("文字被物体遮挡（实验）", isOn: $occlusion).onChange(of: occlusion) { _, on in
                if on && speed != 1.0 { speed = 1.0 }
                invalidate()
            }
            if occlusion {
                Text("遮挡为逐帧抠像：只支持 1× 速度、片段 ≤ 3 秒、输出约 720p，导出需 30 秒以上，且成片不含声音。")
                    .font(.caption).foregroundStyle(.orange)
            }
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
            duration = assetDuration
            // iOS Live Photos are designed around ~3 seconds and only play a short window
            // around the still frame, so a short default with a centred cover is what users
            // actually see. Longer clips stay available but are labelled as partial playback.
            length = ClipDefaults.initialLength(sourceDuration: assetDuration)
            loading = false
            still = min(coverLimit, ClipDefaults.initialStill(outputDuration: outputDuration))
            livePreview.configure(url: videoURL, start: start, length: length, speed: speed, muted: muted)
            sourcePlayhead = start
            refreshCover()
        } catch { loading = false; message = error.localizedDescription }
    }
    private func normalizeTiming() {
        start = min(max(0, start), max(0, duration - min(0.05, length)))
        length = min(max(0.01, length), maxLength)
        still = min(still, coverLimit)
        invalidate()
        updateLivePreview()
    }
    private func updateLivePreview() {
        livePreview.update(start: start, length: length, speed: speed, muted: muted)
        sourcePlayhead = livePreview.sourceTime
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
    /// Applies the draft either to a new layer or to the layer being edited.
    private func applyTextDraft() {
        let value = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = editingLayer {
            defer { editingLayer = nil }
            guard let index = layers.firstIndex(where: { $0.id == id }),
                  case .text(_, let font, let color) = layers[index].content else { return }
            if value.isEmpty {
                layers.remove(at: index)
                selected = nil
            } else {
                layers[index].content = .text(String(value.prefix(160)), font: font, color: color)
            }
            invalidate()
            return
        }
        guard !value.isEmpty else { return }
        let font = UIFont.boldSystemFont(ofSize: renderSize.width * 0.055)
        let layer = StudioLayer(content: .text(String(value.prefix(160)), font: font, color: .white),
                                size: CGSize(width: 0.8, height: 0.22))
        layers.append(layer)
        selected = layer.id
        invalidate()
    }

    private func commitEditing(target: UUID, current: StudioLayer) {
        textDraft = layerText(current)
        editingLayer = target
        textDialog = true
    }

    private func layerText(_ layer: StudioLayer) -> String {
        if case .text(let value, _, _) = layer.content { return value }
        return ""
    }

    private func layerKind(_ layer: StudioLayer) -> String {
        switch layer.content {
        case .text: return "（文字）"
        case .image: return "（图片）"
        case .gif: return "（GIF）"
        }
    }

    /// A fresh binding each call, so a reordered array cannot leave a stale index.
    private func layerBinding(id: UUID) -> Binding<StudioLayer>? {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return nil }
        return $layers[index]
    }

    @ViewBuilder private func layerSliders(id: UUID) -> some View {
        if let binding = layerBinding(id: id) {
            Group {
                Slider(value: Binding(
                    get: { Double(binding.wrappedValue.center.x) },
                    set: { binding.wrappedValue.center.x = CGFloat($0); invalidate() }
                ), in: 0...1) { Text(String(format: "左右 %.0f%% · 画面水平位置", Double(binding.wrappedValue.center.x) * 100)) }
                Slider(value: Binding(
                    get: { Double(binding.wrappedValue.center.y) },
                    set: { binding.wrappedValue.center.y = CGFloat($0); invalidate() }
                ), in: 0...1) { Text(String(format: "上下 %.0f%% · 画面垂直位置", Double(binding.wrappedValue.center.y) * 100)) }
                Slider(value: Binding(
                    get: { Double(binding.wrappedValue.size.width) },
                    set: { resizeLayer(binding, width: $0) }
                ), in: 0.04...1.4) { Text(String(format: "大小 %.0f%% · 等比缩放图层", Double(binding.wrappedValue.size.width) * 100)) }
                Slider(value: Binding(
                    get: { Double(binding.wrappedValue.rotation) },
                    set: { binding.wrappedValue.rotation = CGFloat($0); invalidate() }
                ), in: -Double.pi...Double.pi) { Text(String(format: "旋转 %.0f° · 整个图层转角", Double(binding.wrappedValue.rotation) * 180 / Double.pi)) }
                if case .text = binding.wrappedValue.content {
                    Slider(value: Binding(
                        get: { Double(binding.wrappedValue.arcSpan) },
                        set: { binding.wrappedValue.arcSpan = CGFloat($0); invalidate() }
                    ), in: 0...Double.pi) { Text(String(format: "弧形 %.0f° · 文字排成弧线（0=直排，180=半圆）", Double(binding.wrappedValue.arcSpan) * 180 / Double.pi)) }
                }
                Slider(value: Binding(
                    get: { Double(binding.wrappedValue.orbitRadius) },
                    set: { binding.wrappedValue.orbitRadius = CGFloat($0); invalidate() }
                ), in: 0...0.35) { Text(String(format: "绕圈半径 %.0f%% · 转圈的距离（0=不绕）", Double(binding.wrappedValue.orbitRadius) * 100)) }
                if binding.wrappedValue.orbitRadius > 0 {
                    Slider(value: Binding(
                        get: { binding.wrappedValue.orbitTurns },
                        set: { binding.wrappedValue.orbitTurns = $0; invalidate() }
                    ), in: 0.3...3) { Text(String(format: "绕圈圈数 %.1f 圈 · 整段播放期间转几圈", binding.wrappedValue.orbitTurns)) }
                }
                Divider()
                Toggle("启用运动效果", isOn: Binding(
                    get: { binding.wrappedValue.motionEnabled },
                    set: { binding.wrappedValue.motionEnabled = $0; invalidate() }
                )).font(.caption)
                Text("默认关闭：文字保持静止。开启才播放已设置的绕圈或轨迹；录制开关只负责记点。")
                    .font(.caption2).foregroundStyle(.secondary)
                Toggle("录制拖拽轨迹", isOn: $recordingTrajectory).font(.caption)
                Text("开启后，把图层拖到新位置就会按当前播放位置记一个点；至少两个点才生效，轨迹优先于绕圈。")
                    .font(.caption2).foregroundStyle(.secondary)
                Text("轨迹点 \(binding.wrappedValue.trajectory.count) 个")
                    .font(.caption2).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("按当前画面记一点") { recordTrajectoryPoint(for: id) }
                    Button("清除轨迹", role: .destructive) { clearTrajectory(for: id) }
                        .disabled(binding.wrappedValue.trajectory.isEmpty)
                }.buttonStyle(.bordered)
            }
            .font(.caption)
        }
    }

    private var presetColors: [UIColor] {
        [.white, .black, .yellow, .systemRed, .systemBlue, .systemGreen, .systemPink]
    }

    private func textFont(of id: UUID) -> UIFont? {
        guard let layer = layers.first(where: { $0.id == id }),
              case .text(_, let font, _) = layer.content else { return nil }
        return font
    }

    private func textIsBold(of id: UUID) -> Bool {
        textFont(of: id)?.fontDescriptor.symbolicTraits.contains(.traitBold) ?? false
    }

    private func setTextColor(_ color: UIColor, id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              case .text(let text, let font, _) = layers[index].content else { return }
        layers[index].content = .text(text, font: font, color: color)
        invalidate()
    }

    private func setTextFontSize(_ points: CGFloat, id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              case .text(let text, let font, let color) = layers[index].content else { return }
        let clamped = max(6, min(400, points))
        layers[index].content = .text(text, font: font.withSize(clamped), color: color)
        invalidate()
    }

    private func toggleBold(id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              case .text(let text, let font, let color) = layers[index].content else { return }
        let wasBold = font.fontDescriptor.symbolicTraits.contains(.traitBold)
        let replacement = UIFont.systemFont(ofSize: font.pointSize, weight: wasBold ? .regular : .bold)
        layers[index].content = .text(text, font: replacement, color: color)
        invalidate()
    }

    /// Reorders in the layer array, which is also the stacking order in the export.
    private func moveLayer(id: UUID, up: Bool) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        let target = up ? index + 1 : index - 1
        guard layers.indices.contains(target) else { return }
        layers.swapAt(index, target)
        invalidate()
    }

    private func duplicateLayer(id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        let source = layers[index]
        let copy = StudioLayer(content: source.content,
                               center: CGPoint(x: min(1, source.center.x + 0.04),
                                               y: min(1, source.center.y + 0.04)),
                               size: source.size,
                               rotation: source.rotation,
                               arcSpan: source.arcSpan,
                               orbitRadius: source.orbitRadius,
                               orbitTurns: source.orbitTurns)
        layers.append(copy)
        selected = copy.id
        invalidate()
    }

    /// Records the layer's current centre at the current playhead position.
    private func recordTrajectoryPoint(for id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        let duration = max(0.001, outputDuration)
        let time = min(max(0, sourcePlayhead - start) / max(speed, 0.0001), duration)
        var points = layers[index].trajectory
        points.append(TrajectoryPoint(time: time,
                                      x: Double(layers[index].center.x),
                                      y: Double(layers[index].center.y)))
        layers[index].trajectory = TrajectoryPath.usablePoints(points, duration: duration)
        invalidate()
    }

    private func clearTrajectory(for id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        layers[index].trajectory = []
        invalidate()
    }

    /// Resizes proportionally so a layer never becomes degenerate.
    private func resizeLayer(_ binding: Binding<StudioLayer>, width newWidth: Double) {
        var size = binding.wrappedValue.size
        let target = CGFloat(max(0.02, min(2, newWidth)))
        let ratio = size.width > 0 ? target / size.width : 1
        size = CGSize(width: target, height: max(0.02, size.height * ratio))
        binding.wrappedValue.size = size
        invalidate()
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
        livePreview.stop(); player?.pause(); selected = nil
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
                                  stillImageTime: still, muteAudio: muted, playbackSpeed: Float(speed),
                                  occlusion: occlusion, overlays: layers.map(\.overlay)) { result in
            Task { @MainActor in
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
    }
    private func saveResult(image: UIImage, url: URL, coverTime: Double) {
        busy = true
        LivePhotoMetadataBuilder.buildAndSaveLivePhoto(image: image, videoURL: url, stillImageTime: coverTime) { result in
            Task { @MainActor in
                busy = false
                switch result {
                case .success(let report): message = report.message
                case .failure(let error): message = "保存失败：\(error.localizedDescription)\n若未授予权限，请到系统设置 → 隐私与安全性 → 照片中允许本 App 添加照片。"
                }
            }
        }
    }
    private func uiError(_ text: String) -> Error { NSError(domain: "StudioEditor", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
}

@MainActor
private struct StudioLayerView: View {
    @Binding var layer: StudioLayer
    let canvas: CGSize
    let renderSize: CGSize
    let playbackTime: Double
    let orbitDuration: Double
    let recordingTrajectory: Bool
    let onRecordTrajectory: () -> Void
    let selected: Bool
    let select: () -> Void
    let changed: () -> Void
    @State private var dragOrigin: CGPoint?
    @State private var scaleOrigin: CGSize?
    @State private var rotationOrigin: CGFloat?
    /// Orbit offset for the current playback frame, or zero when orbiting is off.
    private var orbit: (x: CGFloat, y: CGFloat) {
        guard layer.motionEnabled, layer.orbitRadius > 0 else { return (0, 0) }
        let angle = OrbitMath.angle(at: playbackTime, duration: orbitDuration, turns: layer.orbitTurns)
        let offset = OrbitMath.orbitOffset(angle: angle,
                                           radiusX: Double(layer.orbitRadius),
                                           radiusY: Double(layer.orbitRadius))
        return (CGFloat(offset.x), CGFloat(offset.y))
    }
    /// Trajectory wins; otherwise static centre plus any orbit offset.
    private var resolvedCenter: CGPoint {
        if recordingTrajectory || !layer.motionEnabled { return layer.center }
        if let point = TrajectoryPath.position(in: layer.trajectory, at: playbackTime, duration: orbitDuration) {
            return CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        }
        return CGPoint(x: layer.center.x + orbit.x, y: layer.center.y + orbit.y)
    }
    var body: some View {
        content
            .frame(width: canvas.width * layer.size.width, height: canvas.height * layer.size.height)
            .overlay { Rectangle().stroke(selected ? Color.orange : Color.clear, style: StrokeStyle(lineWidth: 2, dash: [5])) }
            .contentShape(Rectangle())
            .rotationEffect(.radians(Double(layer.rotation)))
            .position(x: canvas.width * resolvedCenter.x, y: canvas.height * resolvedCenter.y)
            .onTapGesture(perform: select)
            .gesture(DragGesture(coordinateSpace: .named("studioCanvas")).onChanged { value in
                select()
                if dragOrigin == nil { dragOrigin = layer.center }
                let origin = dragOrigin ?? layer.center
                layer.center = CGPoint(x: min(1, max(0, origin.x + value.translation.width / max(canvas.width, 1))), y: min(1, max(0, origin.y + value.translation.height / max(canvas.height, 1))))
                changed()
            }.onEnded { _ in
                dragOrigin = nil
                if recordingTrajectory { onRecordTrajectory() }
            })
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
            // Same rasterizer as the exporter, so arcs and fonts cannot drift apart.
            Image(uiImage: TextRasterizer.image(
                text: text, font: font, color: color,
                size: CGSize(width: renderSize.width * layer.size.width,
                             height: renderSize.height * layer.size.height),
                arcSpan: layer.arcSpan, forPreview: true))
                .resizable().scaledToFit()
        case .image(let image): Image(uiImage: image).resizable().scaledToFit()
        case .gif(let data):
            AnimatedGIFPreview(data: data, playbackTime: playbackTime)
        }
    }
}
