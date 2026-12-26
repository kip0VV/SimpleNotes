#!/bin/bash
# Date board integration tests use an isolated defaults domain and temporary notes.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
test_app="$project_root/build/NavigationRevisionTests.app"
mkdir -p "$test_app/Contents/MacOS" "$test_app/Contents/Resources"
cat > "$test_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kip0vv.SimpleNotes.navigation-revision-tests</string>
<key>CFBundleName</key><string>NavigationRevisionTests</string>
<key>CFBundleExecutable</key><string>NavigationRevisionTests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
cp "$project_root"/Resources/*.js "$project_root"/Resources/*.css "$test_app/Contents/Resources/"
source_files=()
while IFS= read -r -d '' source_file; do source_files+=("$source_file"); done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
suite=NavigationRevision
case "${1:-}" in
  --panel-tabs) suite=PanelTabs; shift ;;
  --editor-polish) suite=EditorPolish; shift ;;
esac
xcrun swiftc -whole-module-optimization -num-threads 3 -swift-version 5 "${source_files[@]}" "$project_root/Tests/$suite/main.swift" \
  -framework Cocoa -framework WebKit -framework QuartzCore -framework Carbon -framework UserNotifications \
  -framework CoreML -framework EventKit -o "$test_app/Contents/MacOS/NavigationRevisionTests"
"$test_app/Contents/MacOS/NavigationRevisionTests" "$@" 2>&1 | tee "$project_root/build/navigation-revision-test-result.txt"
