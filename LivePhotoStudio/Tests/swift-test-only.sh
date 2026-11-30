#!/bin/bash
# Runs swift test in a scratch copy so no .build lands in the workspace.
set -u
WORK=/tmp/lps-swift-test
rm -rf "$WORK"
mkdir -p "$WORK"
cp -a /src/. "$WORK"/ 2>/dev/null
cd "$WORK" || exit 1
swift test > /tmp/swift-test.log 2>&1
rc=$?
grep -E "Executed [0-9]+ tests" /tmp/swift-test.log | tail -1
if [ "$rc" -ne 0 ]; then
  echo "--- errors ---"
  grep -E "error:" /tmp/swift-test.log | head -20
fi
echo "SWIFT_TEST_RC=$rc"
cd /tmp && rm -rf "$WORK"
exit "$rc"
