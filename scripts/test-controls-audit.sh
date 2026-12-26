#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
run_root="$(mktemp -d "${TMPDIR:-/tmp}/knota-controls-audit.XXXXXX")"
trap 'rm -rf "$run_root"' EXIT
app="$run_root/ControlReferenceTests.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/usr/libexec/PlistBuddy -c "Add CFBundleIdentifier string io.github.kip0vv.SimpleNotes.control-reference-tests" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add CFBundleExecutable string ControlReferenceTests" "$app/Contents/Info.plist"
cp "$project_root"/Resources/*.js "$project_root"/Resources/*.css "$app/Contents/Resources/"
source_files=()
while IFS= read -r -d '' source_file; do source_files+=("$source_file"); done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
xcrun swiftc -whole-module-optimization -num-threads 3 -swift-version 5 "${source_files[@]}" "$project_root/Tests/ControlsAudit/main.swift" \
  -framework Cocoa -framework WebKit -framework QuartzCore -framework Carbon -framework UserNotifications \
  -framework CoreML -framework EventKit -o "$app/Contents/MacOS/ControlReferenceTests"
CONTROL_SNAPSHOTS="${CONTROL_SNAPSHOTS:-$run_root}" "$app/Contents/MacOS/ControlReferenceTests" "$@"
