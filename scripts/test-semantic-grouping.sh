#!/bin/bash
# Only semantic grouping, exclusion flags, and their native UI/file-operation integration.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$project_root/scripts/prepare-semantic-model.py"
test_app="$project_root/build/SemanticGroupingTests.app"
mkdir -p "$test_app/Contents/MacOS" "$test_app/Contents/Resources"
cat > "$test_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kip0vv.SimpleNotes.semantic-tests</string>
<key>CFBundleExecutable</key><string>SemanticGroupingTests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
ln -sfn "$project_root/build/semantic-model" "$test_app/Contents/Resources/SemanticModel"
source_files=()
while IFS= read -r -d '' source_file; do
  source_files+=("$source_file")
done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
xcrun swiftc -swift-version 5 "${source_files[@]}" "$project_root/Tests/SemanticGrouping/main.swift" \
  -framework Cocoa -framework WebKit -framework QuartzCore -framework Carbon \
  -framework UserNotifications -framework CoreML -framework EventKit -o "$test_app/Contents/MacOS/SemanticGroupingTests"
"$test_app/Contents/MacOS/SemanticGroupingTests" "$project_root/Tests/SemanticGrouping/tokenizer-reference.json" "$project_root/build" 2>&1 | tee "$project_root/build/semantic-grouping-test-result.txt"
