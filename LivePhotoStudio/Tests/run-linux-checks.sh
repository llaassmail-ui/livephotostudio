#!/bin/bash
# Runs the pure-logic XCTest suites via SwiftPM on Linux, plus a syntax parse of all sources.
# Real XCTest is used (not a custom harness), so failures surface through swift test's exit code.
#
# Works both locally (repo mounted at /src) and in GitHub Actions (checkout location),
# so the LivePhotoStudio directory is located rather than assumed.
set -u
if [ -d /src ] && [ -f /src/MediaTiming.swift ]; then
  ROOT=/src
else
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
cd "$ROOT" || exit 1
echo "ROOT=$ROOT"
status=0

echo "=== manifest consistency ==="
if command -v python3 >/dev/null 2>&1; then
  if python3 "$ROOT/Tests/check-manifest.py"; then :; else status=1; fi
else
  echo "python3 not available; skipping manifest check"
  status=1
fi

echo "=== swift test (pure logic) ==="
# Build in a scratch copy so `swift test` never leaves a .build cache inside the workspace.
WORK=/tmp/lps-check
rm -rf "$WORK"
mkdir -p "$WORK"
cp -a "$ROOT"/. "$WORK"/ 2>/dev/null
if ( cd "$WORK" && swift test > /tmp/xctest.log 2>&1 ); then
  grep -E 'Executed [0-9]+ tests' /tmp/xctest.log | tail -1
  echo "XCTEST_PASS"
else
  grep -E 'error:' /tmp/xctest.log | head -20
  tail -5 /tmp/xctest.log
  echo "XCTEST_FAIL"
  status=1
fi
rm -rf "$WORK"

echo "=== syntax parse (all sources) ==="
bash "$ROOT/Tests/parse-check.sh" || status=1

echo "=== upload package consistency ==="
if command -v python3 >/dev/null 2>&1; then
  if python3 "$ROOT/Tests/check-upload-zip.py"; then :; else status=1; fi
else
  echo "python3 not available; skipping upload zip check"
fi

echo "=== summary ==="
if [ "$status" -eq 0 ]; then echo "ALL LINUX CHECKS PASSED"; else echo "SOME CHECKS FAILED"; fi
exit "$status"
