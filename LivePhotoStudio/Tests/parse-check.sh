#!/bin/bash
# Linux-side syntax check for every Swift source. Imports of UIKit/Photos/AVFoundation
# cannot resolve on Linux, so -parse is used: it validates Swift grammar and structure,
# not Apple SDK availability.
#
# Works both locally (repo mounted at /src) and in GitHub Actions, so the directory is
# located rather than assumed.
set -u
if [ -d /src ] && [ -f /src/MediaTiming.swift ]; then
  ROOT=/src
else
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
cd "$ROOT" || exit 1

fail=0
for f in MediaTiming.swift GIFTiming.swift OverlayLayout.swift \
         TimingBounds.swift ComposedVideoPolicy.swift LivePhotoSaveOutcome.swift LivePhotoSaveReport.swift OrbitMath.swift TrajectoryPath.swift ClipDefaults.swift OccludedVideoRenderer.swift TextRasterizer.swift OverlayGeometry.swift OverlayTextMetrics.swift LivePhotoComposer.swift LivePhotoMetadataBuilder.swift \
         ContentView.swift LivePhotoEditorView.swift VideoToLiveView.swift \
         ZLPhotoPickerWrapper.swift LivePhotoStudioApp.swift \
         TimelineTrimView.swift LivePreviewController.swift AnimatedGIFPreview.swift; do
  printf '%-34s ' "$f"
  if swiftc -parse "$f" >/tmp/parse.log 2>&1; then
    echo PARSE_OK
  else
    echo PARSE_FAIL
    fail=1
    head -5 /tmp/parse.log
  fi
done
exit $fail
