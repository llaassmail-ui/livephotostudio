import SwiftUI
import UIKit
import AVFoundation

/// All bindings and callbacks use SOURCE seconds, before playback speed is applied.
/// Dragging a handle keeps the opposite edge fixed; dragging the playhead scrubs the source.
struct TimelineTrimView: View {
    let videoURL: URL
    let totalDuration: Double
    @Binding var start: Double
    @Binding var length: Double
    @Binding var playhead: Double
    let playbackSpeed: Double
    var onScrub: (Double) -> Void
    var onTrimChanged: () -> Void

    @State private var thumbnails: [UIImage?] = []
    @State private var dragRange: ClosedRange<Double>?
    @State private var thumbnailFailed = false
    private let stripHeight: CGFloat = 62
    private let handleWidth: CGFloat = 22

    private var duration: Double { totalDuration.isFinite ? max(0, totalDuration) : 0 }
    private var minimum: Double { min(0.1, duration) }
    // Very slow externally supplied speeds cannot satisfy both bounds. The minimum clip
    // length wins in that impossible case; supported editor speeds (0.5–2x) never conflict.
    private var maximum: Double {
        let speed = playbackSpeed.isFinite && playbackSpeed > 0 ? playbackSpeed : 1
        return min(duration, max(minimum, 15 * speed))
    }
    private var selection: ClosedRange<Double> { normalized(start: start, length: length) }
    private var thumbnailKey: String { videoURL.absoluteString + "|" + String(duration) }

    var body: some View {
        VStack(spacing: 9) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - handleWidth)
                let inset = handleWidth / 2
                let left = x(selection.lowerBound, width: width) + inset
                let right = x(selection.upperBound, width: width) + inset
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        ForEach(0..<12, id: \.self) { index in
                            ZStack {
                                Color.secondary.opacity(0.18)
                                if thumbnails.indices.contains(index), let image = thumbnails[index] {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    Image(systemName: "film").foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: width / 12, height: stripHeight)
                            .clipped()
                        }
                    }
                    .frame(width: width, height: stripHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .offset(x: inset)

                    Color.black.opacity(0.48)
                        .frame(width: max(0, left - inset), height: stripHeight).offset(x: inset)
                    Color.black.opacity(0.48)
                        .frame(width: max(0, width + inset - right), height: stripHeight).offset(x: right)
                    Rectangle().stroke(Color.yellow, lineWidth: 3)
                        .frame(width: max(0, right - left), height: stripHeight)
                        .offset(x: left)
                        .allowsHitTesting(false)

                    // A full-strip drag is an easy scrub target in addition to the marker.
                    Color.clear.frame(width: width, height: stripHeight)
                        .contentShape(Rectangle()).offset(x: inset)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            scrub(seconds: Double(value.location.x / width) * duration)
                        })

                    handle(at: left, edge: .left, width: width)
                    handle(at: right, edge: .right, width: width)
                    Rectangle().fill(.white)
                        .frame(width: 3, height: stripHeight + 12)
                        .overlay(alignment: .top) {
                            RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 14, height: 10)
                        }
                        .frame(width: 26, height: stripHeight + 12)
                        .contentShape(Rectangle())
                        .offset(x: inset + x(clamp(playhead, to: selection), width: width) - 13, y: -6)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trimTimeline"))
                            .onChanged { value in
                                scrub(seconds: Double((value.location.x - inset) / width) * duration)
                            })
                        .accessibilityLabel("播放位置")
                        .accessibilityValue(label(clamp(playhead, to: selection)))
                }
                .coordinateSpace(name: "trimTimeline")
            }
            .frame(height: stripHeight + 6)
            .disabled(duration <= 0)
            HStack {
                Text("起点 " + label(selection.lowerBound))
                Spacer()
                Text("片段 " + label(selection.upperBound - selection.lowerBound))
                Spacer()
                Text("终点 " + label(selection.upperBound))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            if thumbnailFailed {
                Text("部分缩略图未能读取，仍可拖动裁剪。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
        .onAppear { normalizeBindings() }
        // Only external constraints are observed. Binding writes never cause recursive
        // onChange callbacks, and thumbnail loading is independent of every drag event.
        .onChange(of: totalDuration) { _, _ in normalizeBindings() }
        .onChange(of: playbackSpeed) { _, _ in normalizeBindings() }
        .task(id: thumbnailKey) { await loadThumbnails() }
    }

    private enum Edge { case left, right }

    private func handle(at position: CGFloat, edge: Edge, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Color.yellow)
            .frame(width: handleWidth, height: stripHeight + 6)
            .overlay { Capsule().fill(Color.black.opacity(0.6)).frame(width: 3, height: 24) }
            .offset(x: position - handleWidth / 2, y: -3)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragRange == nil { dragRange = selection }
                    guard let original = dragRange else { return }
                    let delta = Double(value.translation.width / width) * duration
                    let range: ClosedRange<Double>
                    switch edge {
                    case .left:
                        let end = original.upperBound
                        let newStart = min(max(original.lowerBound + delta, max(0, end - maximum)), max(0, end - minimum))
                        range = newStart...end
                    case .right:
                        let newEnd = min(max(original.upperBound + delta, original.lowerBound + minimum), min(duration, original.lowerBound + maximum))
                        range = original.lowerBound...max(original.lowerBound, newEnd)
                    }
                    apply(range)
                }
                .onEnded { _ in dragRange = nil })
            .accessibilityLabel(edge == .left ? "裁剪起点" : "裁剪终点")
    }

    private func normalized(start proposedStart: Double, length proposedLength: Double) -> ClosedRange<Double> {
        guard duration > 0 else { return 0...0 }
        let size = min(max(proposedLength.isFinite ? proposedLength : minimum, minimum), maximum)
        let begin = min(max(proposedStart.isFinite ? proposedStart : 0, 0), max(0, duration - size))
        return begin...(begin + size)
    }

    private func normalizeBindings() {
        dragRange = nil
        apply(selection)
    }

    private func apply(_ range: ClosedRange<Double>) {
        let range = normalized(start: range.lowerBound, length: range.upperBound - range.lowerBound)
        let newLength = range.upperBound - range.lowerBound
        let changed = start != range.lowerBound || length != newLength
        start = range.lowerBound
        length = newLength
        let newPlayhead = clamp(playhead, to: range)
        if playhead != newPlayhead { playhead = newPlayhead; onScrub(newPlayhead) }
        if changed { onTrimChanged() }
    }

    private func scrub(seconds: Double) {
        let value = clamp(seconds, to: selection)
        playhead = value
        onScrub(value)
    }

    private func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value.isFinite ? value : range.lowerBound, range.lowerBound), range.upperBound)
    }

    private func x(_ seconds: Double, width: CGFloat) -> CGFloat {
        duration > 0 ? CGFloat(seconds / duration) * width : 0
    }

    private func label(_ seconds: Double) -> String { String(format: "%.2f 秒", seconds) }

    @MainActor private func loadThumbnails() async {
        thumbnails = []
        thumbnailFailed = false
        guard duration > 0 else { return }
        let url = videoURL
        let seconds = duration
        let worker = Task.detached(priority: .utility) { () -> [UIImage?] in
            let request = TimelineThumbnailRequest(url: url)
            return await withTaskCancellationHandler(operation: {
                var images: [UIImage?] = []
                for index in 0..<12 {
                    guard !Task.isCancelled else { return [] }
                    // Centre each cell sample; never request the exclusive asset end.
                    let time = CMTime(seconds: seconds * (Double(index) + 0.5) / 12, preferredTimescale: 60000)
                    do {
                        let result = try await request.generator.image(at: time)
                        images.append(UIImage(cgImage: result.image))
                    } catch {
                        guard !Task.isCancelled else { return [] }
                        images.append(nil)
                    }
                }
                return images
            }, onCancel: { request.generator.cancelAllCGImageGeneration() })
        }
        let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        thumbnails = result
        thumbnailFailed = result.contains { $0 == nil }
    }
}

/// Owns a generator used only by one background task. Cancellation is explicitly supported
/// by AVAssetImageGenerator; the unchecked annotation only bridges its Swift 5 SDK types.
private final class TimelineThumbnailRequest: @unchecked Sendable {
    let generator: AVAssetImageGenerator
    init(url: URL) {
        generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 180, height: 180)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)
    }
}
