#!/bin/bash
set -eu
output="$PWD/$1"
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
app="$tmp/Fixture.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string jp.hagakiatena.fixture "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp ../Prototype/Fonts/*.ttf ../Prototype/Fonts/*-OFL.txt "$app/Contents/Resources"/
swiftc -D DEVELOPER_PRINT -module-cache-path build/ModuleCache -target arm64-apple-macos14.0 \
  Typesetting.swift Postcard.swift Recipient.swift Sender.swift CSV.swift Store.swift BookModel.swift BookView.swift Output.swift Editor.swift Tests/Controls.swift -o "$app/Contents/MacOS/HagakiAtena"
open -n -W --stdout "$tmp/out" --stderr "$tmp/err" "$app" --args "$tmp/fixture.sqlite3" "$output"
cat "$tmp/err" "$tmp/out"
grep -q 'PASS 追加・編集・削除' "$tmp/out"
grep -q 'PASS CSVの選択' "$tmp/out"
grep -q 'PASS 差出人設定の確定' "$tmp/out"
grep -q 'PASS 印刷対象の個別' "$tmp/out"
grep -q "PASS 送付記録の別窓" "$tmp/out"
grep -q 'PASS プレビューでチェック' "$tmp/out"
grep -q 'PASS 補正の確定と取消' "$tmp/out"
grep -q 'PASS ページ範囲' "$tmp/out"
grep -q 'PASS 開発者2ページ' "$tmp/out"
grep -q 'PASS 未選択補正' "$tmp/out"
grep -q 'PASS 非表示宛先の出力エラー' "$tmp/out"
