#!/bin/bash
# Actual AppKit and WKWebView workflow, synthetic data and separate output.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
qa="${BOTTOM_MAP_QA_BUILD:-$(mktemp -d /tmp/knota-bottom-map-qa.XXXXXX)}"
mkdir -p "$qa"
test_app="$qa/BottomMapAcceptance.app"
mkdir -p "$test_app/Contents/MacOS" "$test_app/Contents/Resources"
cat > "$test_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kip0vv.SimpleNotes.bottom-map-acceptance</string>
<key>CFBundleName</key><string>BottomMapAcceptance</string>
<key>CFBundleExecutable</key><string>BottomMapAcceptance</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
cp "$project_root"/Resources/*.js "$project_root"/Resources/*.css "$test_app/Contents/Resources/"
source_files=()
while IFS= read -r -d '' source_file; do source_files+=("$source_file"); done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
echo "QA output: $qa"
xcrun swiftc -whole-module-optimization -num-threads 3 -swift-version 5 "${source_files[@]}" "$project_root/Tests/BottomMapAcceptance/main.swift" \
  -framework Cocoa -framework WebKit -framework QuartzCore -framework Carbon -framework UserNotifications \
  -framework CoreML -framework EventKit -o "$test_app/Contents/MacOS/BottomMapAcceptance" 2>&1 | tee "$qa/build.log"
export BOTTOM_MAP_SNAPSHOTS="${BOTTOM_MAP_SNAPSHOTS:-$qa/snapshots}"
mkdir -p "$BOTTOM_MAP_SNAPSHOTS"
if [[ "${1:-}" == "--restart-only" ]]; then
  shift
else
  "$test_app/Contents/MacOS/BottomMapAcceptance" "$@" 2>&1 | tee "$qa/acceptance.log"
fi
# Two genuinely separate app processes sharing only the dedicated test domain
# and a guarded, script-created temp library. Both terminate before cleanup.
restart_fixture="$(mktemp -d /tmp/knota-bottom-map-restart.XXXXXX)"
trap 'rm -rf -- "$restart_fixture"' EXIT
export BOTTOM_MAP_RESTART_FIXTURE="$restart_fixture"
"$test_app/Contents/MacOS/BottomMapAcceptance" --restart-seed 2>&1 | tee "$qa/restart-seed.log"
"$test_app/Contents/MacOS/BottomMapAcceptance" --restart-check 2>&1 | tee "$qa/restart-check.log"
