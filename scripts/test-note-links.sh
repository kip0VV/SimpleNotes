#!/bin/bash
# Portable note identity and derived graph checks, synthetic fixtures only.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
test_app="$project_root/build/NoteLinksTests.app"
mkdir -p "$test_app/Contents/MacOS" "$test_app/Contents/Resources"
cat > "$test_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kip0vv.SimpleNotes.note-links-tests</string>
<key>CFBundleName</key><string>NoteLinksTests</string>
<key>CFBundleExecutable</key><string>NoteLinksTests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
cp "$project_root/Resources/markdown-it.min.js" "$project_root/Resources/markdown-math.js" \
  "$project_root/Resources/note-colors.js" "$test_app/Contents/Resources/"
source_files=()
while IFS= read -r -d '' source_file; do source_files+=("$source_file"); done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
xcrun swiftc -swift-version 5 "${source_files[@]}" "$project_root/Tests/NoteLinks/main.swift" \
  -framework Cocoa -framework WebKit -framework JavaScriptCore -framework QuartzCore -framework Carbon -framework UserNotifications \
  -framework CoreML -framework EventKit -o "$test_app/Contents/MacOS/NoteLinksTests"
"$test_app/Contents/MacOS/NoteLinksTests" 2>&1 | tee "$project_root/build/note-links-test-result.txt"
