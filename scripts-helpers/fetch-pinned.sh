#!/usr/bin/env bash
set -euo pipefail

# Download one file and refuse to hand it over unless its SHA256 matches.
# See scripts-helpers/README.md for when and why.
usage() { echo "Usage: bash scripts-helpers/fetch-pinned.sh <url> <sha256> <destination>" >&2; exit 2; }
[[ $# -eq 3 ]] || usage

url=$1 expected=$2 dest=$3
tmp=$(mktemp)
trap 'rm -f -- "$tmp"' EXIT

curl -fsSL --retry 3 --connect-timeout 15 -o "$tmp" "$url" || {
    echo "download failed: $url" >&2
    exit 1
}
actual=$(sha256sum "$tmp" | awk '{print $1}')
if [[ $actual != "$expected" ]]; then
    echo "checksum mismatch for $url" >&2
    echo "  expected: $expected" >&2
    echo "  actual:   $actual" >&2
    exit 1
fi
install -D -m 0644 "$tmp" "$dest"
echo "verified $dest ($expected)"
