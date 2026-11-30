import SwiftUI
import AVFoundation
import Combine

/// Original-media preview only: no render/export work is performed here.
/// Times accepted and published by this object are on the SOURCE timeline.
/// The owning UI must call clear() when the editor disappears.
@MainActor
final class LivePreviewController: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var sourceTime: Double = 0
    @Published private(set) var isPlaying = false

    private var observer: Any?
    private var generation: UInt64 = 0
    private var segmentStart: Double = 0
    private var segmentLength: Double = 1
    private var playbackSpeed: Float = 1
    private var seeking = false

    private var segmentEnd: Double { segmentStart + segmentLength }

    func configure(url: URL, start: Double, length: Double, speed: Double, muted: Bool) {
        clear()
        activatePlaybackSession()
        setParameters(start: start, length: length, speed: speed, muted: muted)
        player.actionAtItemEnd = .pause
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        installObserver()
        seek(segmentStart)
    }

    /// Parameter changes preserve the user's play/pause intent. A paused seek still
    /// displays the selected frame through AVPlayerLayer.
    func update(start: Double, length: Double, speed: Double, muted: Bool) {
        let rangeChanged = segmentStart != sanitizedStart(start)
            || segmentLength != sanitizedLength(length)
        setParameters(start: start, length: length, speed: speed, muted: muted)
        guard player.currentItem != nil else { return }
        if rangeChanged || sourceTime < segmentStart || sourceTime >= segmentEnd {
            seek(min(max(sourceTime, segmentStart), lastFrameTime))
        } else if isPlaying && !seeking {
            player.rate = playbackSpeed
        }
    }

    /// Seek takes an absolute SOURCE time, not time relative to the selection.
    func seek(_ sourceSeconds: Double) {
        guard let item = player.currentItem else { return }
        generation &+= 1
        let request = generation
        let seconds = sourceSeconds.isFinite ? sourceSeconds : segmentStart
        let target = min(max(seconds, segmentStart), lastFrameTime)
        sourceTime = target
        seeking = true
        player.pause()
        item.cancelPendingSeeks()
        player.seek(to: CMTime(seconds: target, preferredTimescale: 60000),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] finished in
            Task { @MainActor [weak self, weak item] in
                guard let self, self.generation == request,
                      let item, self.player.currentItem === item else { return }
                self.seeking = false
                // Superseded/cancelled seeks must never restart playback.
                guard finished else { return }
                if self.isPlaying { self.player.rate = self.playbackSpeed }
            }
        }
    }

    func toggle() {
        guard player.currentItem != nil else { return }
        if isPlaying {
            stop()
        } else {
            isPlaying = true
            if sourceTime < segmentStart || sourceTime >= lastFrameTime {
                seek(segmentStart)
            } else if !seeking {
                player.rate = playbackSpeed
            }
        }
    }

    /// Pauses in place; does not discard the last displayed frame.
    func stop() {
        isPlaying = false
        player.pause()
    }

    /// Explicit lifecycle cleanup. Deliberately not called from deinit: that avoids
    /// invoking main-actor-isolated methods from a nonisolated deinitializer in Swift 5.
    func clear() {
        generation &+= 1
        isPlaying = false
        seeking = false
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        if let observer {
            player.removeTimeObserver(observer)
            self.observer = nil
        }
        player.replaceCurrentItem(with: nil)
        sourceTime = 0
    }

    /// The default audio session category is `.ambient`, which the iPhone's side switch
    /// silences. Users read that as "the app is muted" even though the exported file keeps
    /// its audio. `.playback` makes the preview audible and matches what gets written out.
    private func activatePlaybackSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    // Stay inside the exclusive segment end even for a short clip.
    private var lastFrameTime: Double {
        max(segmentStart, segmentEnd - min(1.0 / 60000, segmentLength / 2))
    }

    private func sanitizedStart(_ value: Double) -> Double {
        value.isFinite ? max(0, value) : 0
    }

    private func sanitizedLength(_ value: Double) -> Double {
        value.isFinite ? max(1.0 / 60000, value) : 1
    }

    private func setParameters(start: Double, length: Double, speed: Double, muted: Bool) {
        segmentStart = sanitizedStart(start)
        segmentLength = sanitizedLength(length)
        playbackSpeed = Float(speed.isFinite && speed > 0 ? min(speed, 4) : 1)
        player.isMuted = muted
    }

    private func installObserver() {
        // Exactly one observer belongs to this player. Configure first calls clear().
        guard observer == nil else { return }
        observer = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30), queue: DispatchQueue.main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem != nil, !self.seeking else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }
                self.sourceTime = seconds
                guard self.isPlaying else { return }
                // Include one observation interval so an item ending exactly at the
                // selection end cannot pause permanently before the next callback.
                let threshold = self.segmentEnd - min(
                    Double(self.playbackSpeed) / 30, self.segmentLength / 2
                )
                if seconds >= threshold || seconds < self.segmentStart {
                    self.seek(self.segmentStart)
                }
            }
        }
    }
}

/// Control-free surface, suitable underneath SwiftUI sticker/text gesture layers.
struct LivePreviewSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerSurfaceView {
        let view = PlayerSurfaceView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerSurfaceView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }

    static func dismantleUIView(_ uiView: PlayerSurfaceView, coordinator: ()) {
        uiView.playerLayer.player = nil
    }
}

final class PlayerSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
