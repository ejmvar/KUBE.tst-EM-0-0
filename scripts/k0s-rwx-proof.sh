#!/usr/bin/env bash
set -euo pipefail

# Prove that two replicas of the same environment really share /env-data: write a
# token through one pod and read it back through the other. This is the property the
# ReadWriteMany claim exists for, and the one a node-local volume cannot have.
# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"
cd "$repo"

usage() {
    cat >&2 <<'USAGE'
Usage: bash scripts/k0s-rwx-proof.sh [environment] [--keep]

Writes a token from one replica of the environment, reads it back through another
replica, and reports both. Requires two running replicas.

  environment   dev (default), test, qa or prod
  --keep        leave the proof file in /env-data instead of removing it
USAGE
    exit 2
}

env_name=${1:-dev}
keep=no
for arg in "$@"; do
    case "$arg" in
        --keep) keep=yes ;;
        -h|--help) usage ;;
        -*) usage ;;
        */*) usage ;;
    esac
done
# The first positional argument is the environment; tolerate `--keep` coming first.
[[ $env_name == --* ]] && env_name=dev

namespace=$K0S_NAMESPACE_PREFIX$env_name
proof_file=/env-data/rwx-proof
require_cluster || exit 1

pods=$(kube -n "$namespace" get pods -l app=joke-app \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null |
    awk 'NF' || true)
pod_count=$(grep -c . <<<"$pods" || true)
if ((pod_count < 2)); then
    echo "need two running replicas in $namespace to prove sharing; found ${pod_count:-0}" >&2
    echo "deploy first: make k0s-envs-deploy" >&2
    exit 1
fi
writer=$(sed -n 1p <<<"$pods")
reader=$(sed -n 2p <<<"$pods")

token="$(date -u +%Y%m%dT%H%M%SZ)-$writer"

kube -n "$namespace" exec "$writer" -- sh -c "printf '%s\n' '$token' > $proof_file" ||
    { echo "could not write through $writer" >&2; exit 1; }

read_back=$(kube -n "$namespace" exec "$reader" -- cat "$proof_file" 2>/dev/null || true)

echo "environment: $env_name ($namespace)"
echo "writer pod: $writer"
echo "reader pod: $reader"
echo "token written by $writer: $token"

if [[ -z $read_back ]]; then
    echo "$reader could not read $proof_file; the two replicas are not sharing it" >&2
    exit 1
fi
echo "token read by $reader: $read_back"
if [[ $read_back != "$token" ]]; then
    echo "the two replicas see different bytes; this is not a shared volume" >&2
    exit 1
fi

if [[ $keep == yes ]]; then
    echo "kept $proof_file in $namespace"
else
    kube -n "$namespace" exec "$writer" -- rm -f "$proof_file" >/dev/null 2>&1 || true
    echo "removed $proof_file from $namespace"
fi
echo "RWX proof passed: a file written by $writer was read by $reader."
