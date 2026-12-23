#!/bin/sh
set -eu

# Run from any working directory. An optional destination is useful for validation.
script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
destination=${1:-"$script_dir"}
mkdir -p "$destination"
destination=$(CDPATH='' cd -- "$destination" && pwd)

temporary=''
trap 'if [ -n "$temporary" ]; then rm -f -- "$temporary"; fi' EXIT
trap 'exit 1' HUP INT TERM

sha256() {
    shasum -a 256 "$1" | cut -d ' ' -f 1
}

while IFS="$(printf '\t')" read -r filename expected url; do
    target="$destination/$filename"
    if [ -f "$target" ]; then
        actual=$(sha256 "$target")
        if [ "$actual" != "$expected" ]; then
            printf '%s: SHA-256 mismatch; existing file preserved\n' "$filename" >&2
            exit 1
        fi
        printf '%s: verified (local)\n' "$filename"
        continue
    fi

    temporary=$(mktemp "$destination/.$filename.XXXXXX")
    curl --fail --location --retry 2 --max-time 120 --output "$temporary" "$url"
    actual=$(sha256 "$temporary")
    if [ "$actual" != "$expected" ]; then
        printf '%s: downloaded SHA-256 mismatch\n' "$filename" >&2
        exit 1
    fi
    mv -- "$temporary" "$target"
    temporary=''
    printf '%s: downloaded and verified\n' "$filename"
done < "$script_dir/sources.tsv"
