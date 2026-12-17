#!/bin/bash
# Deliberately compile/run only the new feature components and their checks.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/simplenotes-features.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT
# UI components share the application palette/button types; compile their dependencies too.
source_files=()
while IFS= read -r -d '' source_file; do source_files+=("$source_file"); done < <(find "$project_root/Sources" -name '*.swift' ! -name main.swift -print0)
xcrun swiftc -whole-module-optimization -num-threads 3 -swift-version 5 "${source_files[@]}" \
  "$project_root/Tests/NoteFeatures/main.swift" \
  -framework Cocoa -framework WebKit -framework PDFKit -framework QuartzCore \
  -framework Carbon -framework UserNotifications -framework CoreML -framework EventKit \
  -o "$test_dir/NoteFeatureTests"
"$test_dir/NoteFeatureTests" "$project_root/Resources"
