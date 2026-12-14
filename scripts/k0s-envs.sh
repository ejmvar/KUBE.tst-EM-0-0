#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/k0s-envs.sh {build|deploy|check|request|teardown}

  build     Build the app image if needed and import it into the k0s containerd.
  deploy    Create or reuse the environment namespaces and roll out two pods in each.
  check     Verify two Ready pods per environment and answer each Service over cluster DNS.
  request <env> <path>  Fetch one path from an environment Service over cluster DNS.
  teardown  Delete only the namespaces this workflow labelled as managed.

Environments are read from K0S_ENVIRONMENTS (default: dev test qa prod).
TEXT
}

# app_image keeps k0s/base/backend.yaml as the single source of the image tag.
app_image() {
    local image
    image=$(sed -n 's/^ *image: *\([^ ]*localhost\/joke-app:[^ ]*\)$/\1/p' "$repo/k0s/base/backend.yaml" |
        head -1)
    if [[ -z $image ]]; then
        echo "Could not read the joke-app image tag from k0s/base/backend.yaml" >&2
        return 1
    fi
    printf '%s\n' "$image"
}

namespace_owner() {
    kube get namespace "$1" -o jsonpath='{.metadata.labels.k0s\.kubernetes-lab\.io/managed}' 2>/dev/null || true
}

ensure_managed_namespace() {
    local env=$1 ns=$2 owner
    if kube get namespace "$ns" >/dev/null 2>&1; then
        owner=$(namespace_owner "$ns")
        if [[ $owner != "$env" ]]; then
            echo "Namespace $ns exists but is not managed by the k0s workflow; refusing to modify it." >&2
            return 1
        fi
        return 0
    fi
    kube create namespace "$ns"
    kube label namespace "$ns" "k0s.kubernetes-lab.io/managed=$env"
}

http_get() {
    local ns=$1 path=$2
    kube -n "$ns" exec deployment/joke-app -- python -c \
        "import urllib.request; print(urllib.request.urlopen('http://joke-app.$ns.svc.cluster.local$path', timeout=5).read().decode().strip())"
}

cmd_build() {
    require_cluster
    local image
    image=$(app_image)
    command -v "$K0S_IMAGE_ENGINE" >/dev/null 2>&1 || {
        echo "Image engine '$K0S_IMAGE_ENGINE' not found; install podman or set K0S_IMAGE_ENGINE=docker." >&2
        return 1
    }

    if ! "$K0S_IMAGE_ENGINE" image inspect "$image" >/dev/null 2>&1; then
        echo "Building $image with $K0S_IMAGE_ENGINE"
        "$K0S_IMAGE_ENGINE" build -t "$image" "$repo/backend/src/backend"
    else
        echo "Image $image already exists in $K0S_IMAGE_ENGINE"
    fi

    mkdir -p "$(dirname -- "$K0S_IMAGE_TAR")"
    # podman save fails with "docker-archive doesn't support modifying existing
    # images" when the target exists, so the previous bundle is removed first.
    rm -f -- "$K0S_IMAGE_TAR"
    case "$K0S_IMAGE_ENGINE" in
        podman) podman save --format docker-archive -o "$K0S_IMAGE_TAR" "$image" ;;
        docker) docker save -o "$K0S_IMAGE_TAR" "$image" ;;
        *)
            echo "Unsupported K0S_IMAGE_ENGINE: $K0S_IMAGE_ENGINE (expected podman or docker)" >&2
            return 1
            ;;
    esac

    sudo "$K0S_BIN" ctr images import "$K0S_IMAGE_TAR"
    if ! sudo "$K0S_BIN" ctr images ls -q | grep -Fq "$image"; then
        echo "Image $image is not in the k0s containerd after the import." >&2
        return 1
    fi
    echo "Image imported into the k0s containerd: $image"
}

cmd_deploy() {
    require_cluster
    wait_cluster_ready
    local env ns
    for env in $K0S_ENVIRONMENTS; do
        if [[ ! -d $repo/k0s/overlays/$env ]]; then
            echo "No k0s overlay at k0s/overlays/$env" >&2
            return 1
        fi
        ns=$K0S_NAMESPACE_PREFIX$env
        ensure_managed_namespace "$env" "$ns"
        kube apply -k "$repo/k0s/overlays/$env"
        kube -n "$ns" rollout status deployment/joke-app --timeout="$K0S_ROLLOUT_WAIT"
        echo "Rolled out $ns"
    done
    echo "Deployed ${K0S_ENVIRONMENTS// /, } with $K0S_EXPECTED_REPLICAS pods each."
}

cmd_check() {
    require_cluster
    wait_cluster_ready
    local env ns owner replicas ready ready_pods endpoints health hostname pod

    for env in $K0S_ENVIRONMENTS; do
        ns=$K0S_NAMESPACE_PREFIX$env
        owner=$(namespace_owner "$ns")
        if [[ $owner != "$env" ]]; then
            echo "Namespace $ns is not managed by the k0s workflow; run k0s:envs:deploy first." >&2
            return 1
        fi

        kube -n "$ns" rollout status deployment/joke-app --timeout="$K0S_ROLLOUT_WAIT"

        replicas=$(kube -n "$ns" get deployment joke-app -o jsonpath='{.spec.replicas}')
        if [[ $replicas != "$K0S_EXPECTED_REPLICAS" ]]; then
            echo "$ns declares $replicas replicas, expected $K0S_EXPECTED_REPLICAS." >&2
            return 1
        fi

        ready=$(kube -n "$ns" get deployment joke-app -o jsonpath='{.status.readyReplicas}')
        if [[ $ready != "$K0S_EXPECTED_REPLICAS" ]]; then
            echo "$ns reports $ready ready replicas, expected $K0S_EXPECTED_REPLICAS." >&2
            kube -n "$ns" get pods -o wide >&2
            return 1
        fi

        ready_pods=$(kube -n "$ns" get pods -l app=joke-app \
            -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' |
            grep -c '^True$' || true)
        if [[ $ready_pods -ne $K0S_EXPECTED_REPLICAS ]]; then
            echo "$ns has $ready_pods Ready pods, expected $K0S_EXPECTED_REPLICAS." >&2
            kube -n "$ns" get pods -o wide >&2
            return 1
        fi

        endpoints=$(kube -n "$ns" get endpoints joke-app -o jsonpath='{.subsets[*].addresses[*].ip}' |
            wc -w)
        if [[ $endpoints -ne $K0S_EXPECTED_REPLICAS ]]; then
            echo "$ns Service has $endpoints endpoints, expected $K0S_EXPECTED_REPLICAS." >&2
            return 1
        fi

        health=$(http_get "$ns" /health)
        if [[ $health != Ok ]]; then
            echo "$ns /health returned '$health', expected 'Ok'." >&2
            return 1
        fi
        hostname=$(http_get "$ns" /health/hostname)
        if [[ ! $hostname =~ ^\(Served\ by:\ (joke-app-[a-z0-9-]+)\)$ ]]; then
            echo "$ns /health/hostname returned '$hostname'." >&2
            return 1
        fi
        pod=${BASH_REMATCH[1]}
        if ! kube -n "$ns" get pods -l app=joke-app -o name | grep -Fxq "pod/$pod"; then
            echo "Service DNS in $ns answered from $pod, which is not a pod in that namespace." >&2
            return 1
        fi

        echo "$ns check passed: $K0S_EXPECTED_REPLICAS/$K0S_EXPECTED_REPLICAS pods Ready, $endpoints endpoints, and cluster DNS answered 'Ok'."
    done
    echo "Environment check passed: ${K0S_ENVIRONMENTS// /, } each run $K0S_EXPECTED_REPLICAS pods."
}

cmd_teardown() {
    if ! cluster_reachable; then
        echo "No reachable k0s cluster; no environment namespaces to remove."
        return 0
    fi
    local env ns owner
    for env in $K0S_ENVIRONMENTS; do
        ns=$K0S_NAMESPACE_PREFIX$env
        if ! kube get namespace "$ns" >/dev/null 2>&1; then
            echo "Namespace $ns is not present."
            continue
        fi
        owner=$(namespace_owner "$ns")
        if [[ $owner != "$env" ]]; then
            echo "Namespace $ns is not managed by the k0s workflow; refusing to delete it." >&2
            return 1
        fi
        kube delete namespace "$ns" --wait=false
        kube wait --for=delete "namespace/$ns" --timeout="$K0S_NAMESPACE_WAIT"
        echo "Removed namespace $ns."
    done
    echo "Teardown passed: only the managed environment namespaces were removed."
}

cmd_request() {
    local env=${1:-} path=${2:-}
    [[ -n $env && -n $path ]] || { usage; exit 2; }
    case " $K0S_ENVIRONMENTS " in
        *" $env "*) ;;
        *) echo "Unknown environment: $env (expected one of: $K0S_ENVIRONMENTS)" >&2; return 2 ;;
    esac
    require_cluster
    http_get "$K0S_NAMESPACE_PREFIX$env" "$path"
}

case "${1:-}" in
    build) cmd_build ;;
    request) shift; cmd_request "${1:-}" "${2:-}" ;;
    deploy) cmd_deploy ;;
    check) cmd_check ;;
    teardown) cmd_teardown ;;
    *) usage; exit 2 ;;
esac