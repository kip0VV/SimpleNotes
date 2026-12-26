#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/simplenotes-widget-processes.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/WidgetJournalProcesses.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$tmp/module-cache"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kip0vv.SimpleNotes.widget-journal-process-tests</string>
<key>CFBundleName</key><string>WidgetJournalProcesses</string>
<key>CFBundleExecutable</key><string>WidgetJournalProcesses</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
# Deliberately no PlugIns/Extensions, signing, LaunchServices registration,
# actual app-group entitlement, user library path or desktop-widget interaction.
# Compile a frozen copy so concurrent agent edits cannot invalidate the build.
cp -R "$repo/Sources" "$tmp/Sources"
cp "$repo/Tests/WidgetJournalProcesses/main.swift" "$tmp/main.swift"
source_files=()
while IFS= read -r -d '' source_file; do source_files+=("$source_file"); done < <(find "$tmp/Sources" -name '*.swift' ! -name main.swift -print0)
xcrun swiftc -whole-module-optimization -num-threads 3 -swift-version 5 -module-cache-path "$tmp/module-cache" "${source_files[@]}" "$tmp/main.swift" \
  -framework Cocoa -framework WebKit -framework QuartzCore -framework Carbon -framework UserNotifications \
  -framework CoreML -framework EventKit -o "$app/Contents/MacOS/WidgetJournalProcesses"
for phase in seed-host closed-widget reconcile-host stale-widget publish-new-host new-root-widget final-host; do
  "$app/Contents/MacOS/WidgetJournalProcesses" "$phase" "$tmp"
done
