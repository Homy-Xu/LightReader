#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
target=${1:-"$PWD/build/轻译点读.app"}
if [[ -e "$target" ]]; then
  print -u2 "目标已存在，请指定一个新的 .app 路径。"
  exit 1
fi
python3 fetch_assets.py
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
swift Design/Icon.swift "$scratch/Reader.iconset"
iconutil -c icns "$scratch/Reader.iconset" -o "$scratch/Reader.icns"
staging="$scratch/轻译点读.app"
mkdir -p "$staging/Contents/MacOS" "$staging/Contents/Resources"
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" *.swift -o "$staging/Contents/MacOS/LightReader"
cp Info.plist "$staging/Contents/Info.plist"
cp -R Engine "$staging/Contents/Resources/"
cp "$scratch/Reader.icns" *.txt assets.json "$staging/Contents/Resources/"
plutil -lint "$staging/Contents/Info.plist"
codesign --force --sign - "$staging"
codesign --verify --strict "$staging"
mkdir -p "${target:h}"
ditto "$staging" "$target"
