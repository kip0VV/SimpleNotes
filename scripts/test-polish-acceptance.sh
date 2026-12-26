#!/bin/bash
# Optional local end-to-end AppKit QA with actual WebKit snapshot pixels.
# Never installs an app, enables widgets or notifications, or uses system Trash.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
qa="${POLISH_QA_BUILD:-$(mktemp -d /tmp/knota-polish-acceptance.XXXXXX)}"
mkdir -p "$qa"
app="$qa/KnotaPolishAcceptance.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kip0vv.SimpleNotes.polish-acceptance</string>
<key>CFBundleName</key><string>KnotaPolishAcceptance</string>
<key>CFBundleExecutable</key><string>KnotaPolishAcceptance</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
cp "$project_root"/Resources/*.js "$project_root"/Resources/*.css "$app/Contents/Resources/"
files=(); while IFS= read -r -d '' f; do files+=("$f"); done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
echo "QA output: $qa"
xcrun swiftc -whole-module-optimization -num-threads 3 -swift-version 5 "${files[@]}" "$project_root/Tests/PolishAcceptance/main.swift" -framework Cocoa -framework WebKit -framework QuartzCore -framework Carbon -framework UserNotifications -framework CoreML -framework EventKit -o "$app/Contents/MacOS/KnotaPolishAcceptance" 2>&1 | tee "$qa/build.log"
export POLISH_QA_SNAPSHOTS="${POLISH_QA_SNAPSHOTS:-$qa/snapshots}"
mkdir -p "$POLISH_QA_SNAPSHOTS"
export POLISH_QA_FIXTURE="$(mktemp -d /tmp/KnotaPolishAcceptance-XXXXXXXX)"
trap 'rm -rf -- "$POLISH_QA_FIXTURE"' EXIT
"$app/Contents/MacOS/KnotaPolishAcceptance" 2>&1 | tee "$qa/runtime.log"
