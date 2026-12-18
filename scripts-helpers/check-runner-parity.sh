#!/usr/bin/env bash
set -euo pipefail

# Fail when Make, Just and mise disagree on a workflow family, or when a target is
# duplicated. A duplicated target is valid syntax in both Make and Just and only
# warns, so a merge that inserted a block twice looks healthy without this.
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo"
families=${FAMILIES:-k0s vm boot}
rc=0

echo '=== duplicate targets'
for f in Makefile justfile; do
    dups=$(grep -E '^[a-z0-9._-]+:' "$f" | sed 's/:.*//' | sort | uniq -d || true)
    if [[ -n $dups ]]; then
        echo "$f: duplicate targets: $dups" >&2
        rc=1
    fi
done
[[ $rc -eq 0 ]] && echo 'no duplicate targets'

echo '=== per-family counts'
for fam in $families; do
    make_n=$(grep -cE "^$fam-" Makefile || true)
    just_n=$(grep -cE "^$fam-" justfile || true)
    toml="mise/tasks/$fam.toml"
    if [[ -f $toml ]]; then
        mise_n=$(python3 - "$toml" <<'PY'
import sys, tomllib
print(len(tomllib.load(open(sys.argv[1], "rb"))))
PY
)
    else
        mise_n=0
    fi
    printf '%-5s make=%s just=%s mise=%s\n' "$fam" "$make_n" "$just_n" "$mise_n"
    if [[ $make_n != "$just_n" ]] || [[ $make_n != "$mise_n" ]]; then
        echo "  $fam disagrees across runners" >&2
        rc=1
    fi
done

exit "$rc"
