#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -O -module-cache-path build/ModuleCache -target arm64-apple-macos14.0 \
  PostalCodes.swift Recipient.swift CSV.swift Tests/PostalTests.swift -o "$tmp/postal"
"$tmp/postal" "$PWD/PostalCodes.zip" "$tmp/PostalCodes.zip" "$@"
