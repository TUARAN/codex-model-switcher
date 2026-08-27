#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build="$root/build"
app="$build/Codex Model Switcher.app"
contents="$app/Contents"
macos="$contents/MacOS"
resources="$contents/Resources"
mkdir -p "$macos" "$resources"

clang -fobjc-arc -framework Cocoa -framework Security -arch arm64 \
  "$root/src/main.m" -o "$build/switcher-arm64"
clang -fobjc-arc -framework Cocoa -framework Security -arch x86_64 \
  "$root/src/main.m" -o "$build/switcher-x86_64"
lipo -create "$build/switcher-arm64" "$build/switcher-x86_64" -output "$macos/CodexModelSwitcher"
cp "$root/scripts/codex-provider-switch" "$resources/codex-provider-switch"
cp "$root/scripts/codex-usage-summary.py" "$resources/codex-usage-summary.py"
chmod 755 "$macos/CodexModelSwitcher" "$resources/codex-provider-switch" "$resources/codex-usage-summary.py"

sed "s/__VERSION__/${VERSION:-1.0.0}/g" "$root/src/Info.plist" > "$contents/Info.plist"
codesign --force --deep --sign - "$app"
mkdir -p "$root/dist"
ditto -c -k --keepParent "$app" "$root/dist/Codex-Model-Switcher-${VERSION:-1.0.0}-macOS.zip"
echo "$app"
