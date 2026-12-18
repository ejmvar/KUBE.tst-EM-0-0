#!/usr/bin/env bash
set -euo pipefail

# Check every environment's permission model in one run.
#
# This is the operator's convenience wrapper. The rules themselves live in
# rustfs-verify-remote.sh, which stays free of Kubernetes on purpose; this script only
# fetches each environment's key from the cluster and calls it, so a partial pass is
# impossible: one failed environment fails the run.
#
# Reads each environment's write-only key from its namespace, plus the root credential
# for cleanup, and reports one line per environment.

usage() {
    cat >&2 <<'TEXT'
Usage: RUSTFS_ENDPOINT=https://... bash scripts/rustfs-verify-all-envs.sh

Needs kubectl access to the cluster (to read each environment's key) and network access to
the endpoint. Environments come from RUSTFS_ENVIRONMENTS, default "dev test qa prod".
TEXT
    exit 2
}

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
endpoint=${RUSTFS_ENDPOINT:-}
[[ -n $endpoint ]] || usage
environments=${RUSTFS_ENVIRONMENTS:-"dev test qa prod"}
namespace_prefix=${K0S_NAMESPACE_PREFIX:-em-}
rustfs_namespace=${RUSTFS_NAMESPACE:-rustfs}
kubeconfig=${K0S_KUBECONFIG:-}

kubectl_for() {
    local ns=$1 secret=$2 key=$3
    if [[ -n $kubeconfig ]]; then
        kubectl --kubeconfig "$kubeconfig" -n "$ns" get secret "$secret" -o jsonpath="{.data.$key}"
    else
        kubectl -n "$ns" get secret "$secret" -o jsonpath="{.data.$key}"
    fi
}

cleanup_ak=$(kubectl_for "$rustfs_namespace" rustfs-root access-key | base64 -d)
cleanup_sk=$(kubectl_for "$rustfs_namespace" rustfs-root secret-key | base64 -d)

failed=0
checked=0
for env in $environments; do
    ak=$(kubectl_for "$namespace_prefix$env" rustfs-env-key access-key 2>/dev/null | base64 -d || true)
    sk=$(kubectl_for "$namespace_prefix$env" rustfs-env-key secret-key 2>/dev/null | base64 -d || true)
    if [[ -z $ak || -z $sk ]]; then
        echo "$env: no write-only key in $namespace_prefix$env; run the keys action" >&2
        failed=1
        continue
    fi
    echo "--- $env"
    if RUSTFS_ENDPOINT="$endpoint" \
        RUSTFS_WRITER_AK="$ak" RUSTFS_WRITER_SK="$sk" \
        RUSTFS_CLEANUP_AK="$cleanup_ak" RUSTFS_CLEANUP_SK="$cleanup_sk" \
        bash "$repo/scripts/rustfs-verify-remote.sh" "$env"; then
        checked=$((checked + 1))
    else
        failed=1
    fi
done

echo
if ((failed == 0)); then
    echo "Permission model holds for all $checked environments: $environments"
    exit 0
fi
echo "At least one environment failed; the run is not a pass." >&2
exit 1
