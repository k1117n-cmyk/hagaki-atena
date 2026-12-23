#!/bin/bash
set -eu
tmp=$(mktemp -d)
cd "$(dirname "$0")/.."
compile() {
  local binary=$1 store=$2
  shift 2
  swiftc "$@" -module-cache-path build/ModuleCache -target arm64-apple-macos14.0 Typesetting.swift Postcard.swift Recipient.swift Sender.swift CSV.swift "$store" Tests/Separation.swift -o "$tmp/$binary"
}
if [[ "${1:-}" == pdf ]]; then
  compile pdf Store.swift
  "$tmp/pdf" "$tmp" HagakiAtena "$2/sample.csv" pdf "$2/はがき宛名印刷.app/Contents/Resources" "$3"
  exit
fi
for app in はがき宛名印刷 開発者用はがき宛名印刷; do
  id=$(plutil -extract CFBundleIdentifier raw "build/$app.app/Contents/Info.plist")
  echo "$app $id"
  if [[ "$app" == はがき宛名印刷 ]]; then test "$id" = jp.hagakiatena.mac; else test "$id" = jp.hagakiatena.mac.developer; fi
done
compile normal Store.swift
compile dev Store.swift -D DEVELOPER_PRINT
normal() { "$tmp/normal" "$tmp" HagakiAtena Distribution/sample.csv "$@"; }
developer() { "$tmp/dev" "$tmp" HagakiAtenaDeveloper Distribution/sample.csv "$@"; }
normal write 初期 6
normal read 初期 6
developer write 試作 2
normal read 初期 6
normal write 通常 4
normal read 通常 4
developer read 試作 2
developer write 変更 3
normal read 通常 4
developer read 変更 3
