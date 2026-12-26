#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
run_root="$(mktemp -d "${TMPDIR:-/tmp}/simplenotes-canvas-table-tests.XXXXXX")"
trap 'rm -rf "$run_root"' EXIT
app="$run_root/CanvasTableRevisionTests.app"
mkdir -p "$app/Contents/MacOS"
/usr/libexec/PlistBuddy -c "Add CFBundleIdentifier string io.github.kip0vv.SimpleNotes.canvas-table-revision-tests" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add CFBundleExecutable string CanvasTableRevisionTests" "$app/Contents/Info.plist"
source_files=()
while IFS= read -r -d '' source_file; do
  source_files+=("$source_file")
done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
xcrun swiftc -whole-module-optimization -num-threads 3 -swift-version 5 "${source_files[@]}" "$project_root/Tests/CanvasTableRevision/main.swift" \
  -framework Cocoa -framework WebKit -framework QuartzCore -framework Carbon -framework UserNotifications \
  -framework CoreML -framework EventKit -o "$app/Contents/MacOS/CanvasTableRevisionTests"
"$app/Contents/MacOS/CanvasTableRevisionTests"
