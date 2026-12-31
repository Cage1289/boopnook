#!/bin/zsh
# Unit tests and a swiftc parity build, side by side (they use separate output
# directories), then the self-test on both binaries.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG="$(mktemp -d)"
trap 'rm -rf "$LOG"' EXIT

swift test >"$LOG/test.log" 2>&1 & tests=$!
scripts/build.sh --toolchain swiftc --sign - --out build/swiftc >"$LOG/swiftc.log" 2>&1 & parity=$!

failed=0
wait $tests || { failed=1; grep -E "✘|error" "$LOG/test.log" | head -40; }
grep -E "Test run with" "$LOG/test.log" || true
wait $parity || { failed=1; grep -E "error" "$LOG/swiftc.log" | head -40; }
(( failed )) && exit 1

swift build --product Rim >/dev/null
echo "▸ self-test (SwiftPM)"; "$(swift build --show-bin-path)/Rim" --selftest | tail -1
echo "▸ self-test (swiftc)"; build/swiftc/Boopnook.app/Contents/MacOS/Boopnook --selftest | tail -1
