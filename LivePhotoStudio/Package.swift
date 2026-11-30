// swift-tools-version: 5.9
// SwiftPM manifest for the platform-independent logic only.
//
// The iOS app itself cannot build here (UIKit/Photos/AVFoundation are Apple-only), but the
// time/geometry/GIF math is pure Foundation. Packaging it lets `swift test` run the real
// XCTest suites on Linux, which is stronger evidence than a syntax parse.
//
// The target is deliberately named LivePhotoStudio so the existing tests' `@testable
// import LivePhotoStudio` works unchanged.
import PackageDescription

let package = Package(
    name: "LivePhotoStudioLogic",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "LivePhotoStudio",
            path: ".",
            sources: [
                "MediaTiming.swift",
                "GIFTiming.swift",
                "OverlayLayout.swift",
                "TimingBounds.swift",
                "ComposedVideoPolicy.swift",
                "LivePhotoSaveOutcome.swift",
                "LivePhotoSaveReport.swift",
                "OverlayGeometry.swift",
                "OrbitMath.swift",
                "ClipDefaults.swift",
                "TrajectoryPath.swift",
                "OverlayTextMetrics.swift",
            ]
        ),
        .testTarget(
            name: "LivePhotoStudioTests",
            dependencies: ["LivePhotoStudio"],
            path: "Tests",
            sources: [
                "MediaTimingTests.swift",
                "GIFOverlayTests.swift",
                "TimingBoundsTests.swift",
                "ComposedVideoPolicyTests.swift",
                "LivePhotoSaveOutcomeTests.swift",
                "LivePhotoSaveReportTests.swift",
                "OverlayGeometryTests.swift",
                "OrbitMathTests.swift",
                "ClipDefaultsTests.swift",
                "TrajectoryPathTests.swift",
                "OverlayTextMetricsTests.swift",
            ]
        ),
    ]
)
