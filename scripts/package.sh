#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
"$project_root/scripts/build.sh" --universal
output="$project_root/build"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$project_root/Resources/Info.plist")
staging=$(mktemp -d "$output/dmg.XXXXXX")
trap 'rm -rf "$staging"' EXIT
cp -R "$output/SimpleNotes.app" "$staging/knota.app"
ln -s /Applications "$staging/Applications"
printf 'Перетащите knota в Applications. При первом запуске выберите папку заметок.\nИнструкция — https://github.com/kip0VV/knota#установка\n' > "$staging/Начните здесь.txt"
hdiutil create -size 256m -fs HFS+ -volname knota -srcfolder "$staging" -format UDZO -ov "$output/knota-$version-universal.dmg"
ditto -c -k --sequesterRsrc --keepParent "$staging/knota.app" "$output/knota-$version-universal.zip"
(cd "$output" && shasum -a 256 "knota-$version-universal.dmg" "knota-$version-universal.zip" > SHA256SUMS.txt)
