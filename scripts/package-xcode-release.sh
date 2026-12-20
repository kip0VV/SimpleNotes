#!/bin/bash
# Package the signed universal WidgetKit product built by the SimpleNotes Xcode scheme.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:?Usage: package-xcode-release.sh /path/to/SimpleNotes.app /output/folder}"
out="${2:?Missing output directory}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
work="$(mktemp -d "$out/.stage.XXXXXX")"
trap 'rm -rf "$work"' EXIT
plist=/usr/libexec/PlistBuddy
codesign --verify --deep --strict "$app"
version="$("$plist" -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
build="$("$plist" -c 'Print CFBundleVersion' "$app/Contents/Info.plist")"
test "$version" = "$("$plist" -c 'Print CFBundleShortVersionString' "$root/Widgets/HostInfo.plist")"
test "$build" = "$("$plist" -c 'Print CFBundleVersion' "$root/Widgets/HostInfo.plist")"
identifier="$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
test -n "$identifier"
staging="$work/disk"
mkdir "$staging"
ditto "$app" "$staging/SimpleNotes.app"
app="$staging/SimpleNotes.app"
shopt -s nullglob
plugins=("$app"/Contents/PlugIns/*.appex)
test "${#plugins[@]}" = 2
for bundle in "$app" "${plugins[@]}"; do
  info="$bundle/Contents/Info.plist"
  executable="$("$plist" -c 'Print CFBundleExecutable' "$info")"
  xcrun lipo "$bundle/Contents/MacOS/$executable" -verify_arch arm64 x86_64
  test "$("$plist" -c 'Print CFBundleShortVersionString' "$info")" = "$version"
  test "$("$plist" -c 'Print CFBundleVersion' "$info")" = "$build"
done
python3 "$root/scripts/prepare-semantic-model.py"
model="$app/Contents/Resources/SemanticModel"
mkdir -p "$model"
cache="$root/build/semantic-model"
ditto "$cache/MeaningEncoder.mlmodelc" "$model/MeaningEncoder.mlmodelc"
cp "$cache/tokenizer.json" "$cache/LICENSE" "$model/"
for license in semantic-model.md sentencepiece.txt darts-clone.txt minilm-base.txt xlm-r-tokenizer.txt; do
  cp "$root/ThirdPartyLicenses/$license" "$model/"
done
# Only the host's seal changed; both signed extensions stay byte-for-byte unchanged.
codesign --force --sign "$identifier" --preserve-metadata=identifier,entitlements,flags,runtime "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$staging/Applications"
printf 'Перетащите SimpleNotes в «Программы». Для виджетов нужна macOS 14 или новее.\nРуководство: https://github.com/kip0VV/SimpleNotes#установка\n' > "$staging/Начните здесь.txt"
name="SimpleNotes-$version-universal"
hdiutil create -fs HFS+ -volname SimpleNotes -srcfolder "$staging" -format UDZO -ov "$out/$name.dmg"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/$name.zip"
(cd "$out" && shasum -a 256 "$name.dmg" "$name.zip" > SHA256SUMS.txt)
printf 'Packaged SimpleNotes %s (build %s)\n' "$version" "$build"
