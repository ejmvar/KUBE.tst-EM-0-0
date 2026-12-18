#!/usr/bin/env bash

# Shared settings and helpers for the k0s workflows.
# Source scripts/env-load.sh first; it defines $repo and loads the project env.

K0S_VERSION=${K0S_VERSION:-v1.37.3+k0s.0}
# Pin the release checksums published in the release sha256sums.txt.
K0S_SUM_AMD64=${K0S_SUM_AMD64:-1104c14987757196b9b7966714aa10bed9a6608cdb5b7f8313d5a9ae709c6840}
K0S_SUM_ARM64=${K0S_SUM_ARM64:-81468a97d4a1d6c86840bcbe90f0af07f4c4b5b6b7bff530cca78ba882a26ec7}
K0S_DOWNLOAD_BASE=${K0S_DOWNLOAD_BASE:-https://github.com/k0sproject/k0s/releases/download/${K0S_VERSION//+/%2B}}

K0S_STATE_DIR=${K0S_STATE_DIR:-$repo/.k0s}
K0S_BIN=${K0S_BIN:-$K0S_STATE_DIR/bin/k0s}
K0S_KUBECONFIG=${K0S_KUBECONFIG:-$K0S_STATE_DIR/admin.conf}
K0S_CONFIG=${K0S_CONFIG:-$repo/k0s/k0s.yaml}
K0S_INSTALLED_CONFIG=${K0S_INSTALLED_CONFIG:-/etc/k0s/k0s.yaml}
K0S_DATA_DIR=${K0S_DATA_DIR:-/var/lib/k0s}
K0S_IMAGE_ENGINE=${K0S_IMAGE_ENGINE:-podman}
K0S_IMAGE_TAR=${K0S_IMAGE_TAR:-$K0S_STATE_DIR/images/joke-app.tar}

K0S_ENVIRONMENTS=${K0S_ENVIRONMENTS-dev test qa prod}
K0S_NAMESPACE_PREFIX=${K0S_NAMESPACE_PREFIX:-em-}
K0S_EXPECTED_REPLICAS=${K0S_EXPECTED_REPLICAS:-2}

K0S_API_PORT=${K0S_API_PORT:-6443}
K0S_API_ALT_PORT=${K0S_API_ALT_PORT:-9443}
K0S_BOOTSTRAP_WAIT=${K0S_BOOTSTRAP_WAIT:-180}
K0S_READY_WAIT=${K0S_READY_WAIT:-180s}
K0S_API_WAIT=${K0S_API_WAIT:-120}
K0S_ROLLOUT_WAIT=${K0S_ROLLOUT_WAIT:-180s}
K0S_NAMESPACE_WAIT=${K0S_NAMESPACE_WAIT:-180s}
K0S_MIN_MEMORY_GB=${K0S_MIN_MEMORY_GB:-4}
K0S_MIN_DISK_GB=${K0S_MIN_DISK_GB:-10}

k0s_arch() {
    case "$1" in
        x86_64|amd64) echo amd64 ;;
        aarch64|arm64) echo arm64 ;;
        *) return 1 ;;
    esac
}

k0s_sum() {
    case "$1" in
        amd64) echo "$K0S_SUM_AMD64" ;;
        arm64) echo "$K0S_SUM_ARM64" ;;
        *) return 1 ;;
    esac
}

# kube runs kubectl against the k0s admin kubeconfig instead of a named context.
kube() {
    kubectl --kubeconfig "$K0S_KUBECONFIG" "$@"
}

k0s_installed() {
    [[ -x $K0S_BIN ]] || return 1
    sudo "$K0S_BIN" status >/dev/null 2>&1
}

cluster_reachable() {
    [[ -f $K0S_KUBECONFIG ]] || return 1
    kube cluster-info >/dev/null 2>&1
}

require_cluster() {
    if ! command -v kubectl >/dev/null 2>&1; then
        echo "kubectl is not on PATH; run this through mise (mise run k0s:...) or add it to PATH." >&2
        return 1
    fi
    if [[ ! -f $K0S_KUBECONFIG ]]; then
        echo "No k0s kubeconfig at $K0S_KUBECONFIG. Run k0s:cluster:up first." >&2
        return 1
    fi
    if ! kube cluster-info >/dev/null 2>&1; then
        echo "The k0s API in $K0S_KUBECONFIG is not reachable. Run k0s:cluster:check." >&2
        return 1
    fi
}

# wait_api polls the API until it answers. The kubeconfig is written before the
# control plane binds its port, so checking once right after `k0s install` reads a
# connection refusal on a healthy cluster.
wait_api() {
    local waited=0
    while ((waited < K0S_API_WAIT)); do
        if kube --request-timeout=5s cluster-info >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    echo "The k0s API did not answer within ${K0S_API_WAIT}s." >&2
    echo "Inspect: sudo journalctl -u k0scontroller" >&2
    return 1
}

wait_cluster_ready() {
    kube wait --for=condition=Ready nodes --all --timeout="$K0S_READY_WAIT"
    kube -n kube-system wait --for=condition=Ready pods --all --timeout="$K0S_READY_WAIT"
}

# node_taints prints the taint keys of every node; --no-taints should leave it empty.
node_taints() {
    kube get nodes -o jsonpath='{.items[*].spec.taints[*].key}'
}