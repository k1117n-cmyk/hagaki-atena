#!/bin/bash
set -eu
output="${1:+$PWD/$1}"
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
swiftc -module-cache-path build/ModuleCache -target arm64-apple-macos14.0 \
  Typesetting.swift Postcard.swift Recipient.swift Sender.swift CSV.swift Store.swift BookModel.swift Tests/Test.swift Tests/CSVTests.swift Tests/PostcardTests.swift -o "$tmp/test"
for phase in write read reopen csv sender two three off targets restored cleared; do
    echo "PROCESS $phase"
    "$tmp/test" "$tmp/fixture.sqlite3" "$phase"
done
echo "PROCESS direct"
"$tmp/test" "$tmp/direct.sqlite3" direct
for phase in history historyRead historyDeleted; do
    echo "PROCESS $phase"
    "$tmp/test" "$tmp/history.sqlite3" "$phase"
done
for phase in history1 history2; do
    echo "PROCESS $phase"
    "$tmp/test" "$tmp/$phase.sqlite3" "$phase"
done
echo "PROCESS proof"
"$tmp/test" "$tmp/proof.sqlite3" proof "${output:-$tmp}"
python3 Tests/measure.py "${output:-$tmp}/layout.pdf" "${output:-$tmp}/sender.pdf"
