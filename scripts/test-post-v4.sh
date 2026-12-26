#!/bin/bash
# Date board integration tests use an isolated defaults domain and temporary notes.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
test_app="$project_root/build/PostV4Tests.app"
mkdir -p "$test_app/Contents/MacOS" "$test_app/Contents/Resources"
cat > "$test_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kip0vv.SimpleNotes.post-v4-tests</string>
<key>CFBundleName</key><string>PostV4Tests</string>
<key>CFBundleExecutable</key><string>PostV4Tests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
cp "$project_root"/Resources/*.js "$project_root"/Resources/*.css "$test_app/Contents/Resources/"
source_files=()
while IFS= read -r -d '' source_file; do source_files+=("$source_file"); done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
suite=PostV4
case "${1:-}" in
  --panel-tabs) suite=PanelTabs; shift ;;
  --editor-polish) suite=EditorPolish; shift ;;
esac
xcrun swiftc -swift-version 5 "${source_files[@]}" "$project_root/Tests/$suite/main.swift" \
  -framework Cocoa -framework WebKit -framework QuartzCore -framework Carbon -framework UserNotifications \
  -framework CoreML -framework EventKit -o "$test_app/Contents/MacOS/PostV4Tests"
"$test_app/Contents/MacOS/PostV4Tests" "$@" 2>&1 | tee "$project_root/build/workspace-test-result.txt"
