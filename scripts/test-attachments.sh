#!/bin/bash
# Pure portable attachment transaction checks; no AppKit or user preferences.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$project_root/build"
xcrun swiftc -swift-version 5 "$project_root/Sources/SimpleNotes/AttachmentStore.swift" \
  "$project_root/Tests/Attachments/main.swift" -o "$project_root/build/AttachmentModelTests"
"$project_root/build/AttachmentModelTests" 2>&1 | tee "$project_root/build/attachments-test-result.txt"
