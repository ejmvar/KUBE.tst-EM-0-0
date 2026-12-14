#!/usr/bin/env bash
set -euo pipefail

# Print the SHA256 of a file, byte for byte, including a trailing newline or not.
# `printf '%s'` and `printf '%s\n'` give different digests; this avoids the question.
usage() { echo "Usage: bash scripts-helpers/sha256-file.sh <file>|-" >&2; exit 2; }
[[ $# -eq 1 ]] || usage

src=$1
if [[ $src == - ]]; then
    sha256sum - | awk '{print $1}'
else
    [[ -f $src ]] || { echo "no such file: $src" >&2; exit 1; }
    sha256sum "$src" | awk '{print $1}'
fi
