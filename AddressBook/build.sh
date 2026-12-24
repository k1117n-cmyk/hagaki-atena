#!/bin/bash
set -eu
cd "$(dirname "$0")"
bundle="build/はがき宛名印刷.app/Contents"
flags=()
if [[ "${1:-}" == "--developer-print" ]]; then
  bundle="build/開発者用はがき宛名印刷.app/Contents"
  flags=(-D DEVELOPER_PRINT)
elif [[ "${1:-}" == "--release" ]]; then
  bundle="build/Release/はがき宛名印刷.app/Contents"
  flags=(-O -whole-module-optimization)
elif [[ -n "${1:-}" ]]; then
  exit 2
fi
mkdir -p "$bundle/MacOS"
mkdir -p "$bundle/Resources"
cp PostalCodes.zip "$bundle/Resources/"
cp AppIcon.icns "$bundle/Resources/"
cp ../Prototype/Fonts/*.ttf ../Prototype/Fonts/*-OFL.txt "$bundle/Resources"/
swiftc ${flags[@]+"${flags[@]}"} -target arm64-apple-macos14.0 -module-cache-path build/ModuleCache \
  App.swift BookModel.swift BookView.swift Output.swift Editor.swift PostalCodes.swift Typesetting.swift Postcard.swift Recipient.swift Sender.swift CSV.swift Store.swift \
  -o "$bundle/MacOS/HagakiAtena"
cp Info.plist "$bundle/Info.plist"
if [[ "${1:-}" == "--developer-print" ]]; then
  plutil -replace CFBundleIdentifier -string jp.hagakiatena.mac.developer "$bundle/Info.plist"
  plutil -replace CFBundleName -string 開発者用はがき宛名印刷 "$bundle/Info.plist"
fi
plutil -lint "$bundle/Info.plist"
echo "$PWD/$bundle/MacOS/HagakiAtena"
