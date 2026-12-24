#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
name=HagakiAtena-0.1-arm64
stage=$(mktemp -d)
dir="$stage/$name"
mkdir -p "$dir/Licenses"
(cd ../Prototype/Fonts && awk -F '\t' '{print $2"  "$1}' sources.tsv | shasum -a 256 -c -)
bash build.sh --release
app="$dir/はがき宛名印刷.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
src="build/Release/はがき宛名印刷.app/Contents"
cp "$src/Info.plist" "$app/Contents/"
cp "$src/MacOS/HagakiAtena" "$app/Contents/MacOS/"
cp "$src/Resources/PostalCodes.zip" "$app/Contents/Resources/"
cp "$src/Resources/AppIcon.icns" "$app/Contents/Resources/"
cp ../Prototype/Fonts/{NotoSansJP,NotoSerifJP,YujiSyuku-Regular}.ttf "$app/Contents/Resources/"
cp ../Prototype/Fonts/{NotoSansJP,NotoSerifJP,YujiSyuku}-OFL.txt "$dir/Licenses/"
cp Distribution/JapanPost-PostalCodes.txt "$dir/Licenses/"
cp Distribution/{README.txt,sample.csv} "$dir/"
cp ../LICENSE "$dir/LICENSE.txt"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
ditto -c -k --norsrc --keepParent "$dir" "$stage/$name.zip"
mv "$stage/$name.zip" "build/Release/$name.zip"
echo "$PWD/build/Release/$name.zip"
