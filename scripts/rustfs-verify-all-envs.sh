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
Usage: bash scripts/rustfs-verify-all-envs.sh

Two prerequisites, and the script says which one is missing rather than printing this text:

  1. kubectl that reaches the cluster, to read each environment's key.
       in the guest:  it works as is
       workstation:   make k0s-kubeconfig, then export K0S_KUBECONFIG=~/.kube/em-k0s.conf
  2. Network access to the endpoint.
       default:  https://<RUSTFS_TAILNET_HOST>, lab-k0s.tailf9cefb.ts.net
       override: RUSTFS_ENDPOINT=https://...

Environments come from RUSTFS_ENVIRONMENTS, default "dev test qa prod".
TEXT
    exit 2
}

fail_preflight() {
    echo "$1" >&2
    exit 2
}

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

# The endpoint has a default because every run in this lab uses the same one, and requiring
# it made the runner fail for a reason nobody could see from the message.
endpoint=${RUSTFS_ENDPOINT:-https://${RUSTFS_TAILNET_HOST:-lab-k0s.tailf9cefb.ts.net}}
environments=${RUSTFS_ENVIRONMENTS:-"dev test qa prod"}
namespace_prefix=${K0S_NAMESPACE_PREFIX:-em-}
rustfs_namespace=${RUSTFS_NAMESPACE:-rustfs}
kubeconfig=${K0S_KUBECONFIG:-}

command -v kubectl >/dev/null 2>&1 ||
    fail_preflight "kubectl is not on PATH. Run this through mise (make k0s-rustfs-verify-all) or from the guest."

# Fail once, with the real cause, instead of failing per environment with a decode error that
# looks like a missing key.
if [[ -n $kubeconfig ]]; then
    kubectl --kubeconfig "$kubeconfig" get --raw /version >/dev/null 2>&1 || reachable=no
else
    kubectl get --raw /version >/dev/null 2>&1 || reachable=no
fi
[[ ${reachable:-yes} == yes ]] ||
    fail_preflight "kubectl cannot reach the cluster. Set K0S_KUBECONFIG to the k0s admin kubeconfig, run make k0s-kubeconfig for a workstation one, or run this inside the guest."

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
