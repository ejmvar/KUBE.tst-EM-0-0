#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"
cd "$repo"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/k0s-storage.sh {state|install|check|teardown}

  state     Report the StorageClass, the provisioner pod, and the PVC of each
            environment, read-only.
  install   Fetch the pinned provisioner manifest, verify its SHA256, apply it,
            mark the class default, and wait for the provisioner to be Ready.
  check     Verify the class is default, the provisioner runs, every environment
            PVC is Bound, and the app reads and writes /global-data.
  teardown  Remove the provisioner and the StorageClass. Claims and data stay.

The manifest is pinned by version and by SHA256, the same way the k0s binary is.
TEXT
}

PROVISIONER_VERSION=${PROVISIONER_VERSION:-v0.0.30}
PROVISIONER_URL=${PROVISIONER_URL:-https://raw.githubusercontent.com/rancher/local-path-provisioner/$PROVISIONER_VERSION/deploy/local-path-storage.yaml}
PROVISIONER_SHA256=${PROVISIONER_SHA256:-fe682186b00400fe7e2b72bae16f63e47a56a6dcc677938c6642139ef670045e}
PROVISIONER_NAMESPACE=${PROVISIONER_NAMESPACE:-local-path-storage}
STORAGE_CLASS=${STORAGE_CLASS:-local-path}
PVC_NAME=${PVC_NAME:-global-data}
STORAGE_WAIT=${STORAGE_WAIT:-120}

fail() { echo "$*" >&2; return 1; }

class_default() {
    kube get storageclass "$STORAGE_CLASS" \
        -o jsonpath='{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}' 2>/dev/null || true
}

provisioner_state() {
    local phase
    phase=$(kube -n "$PROVISIONER_NAMESPACE" get pods \
        -l app=local-path-provisioner -o jsonpath='{.items[0].status.phase}' 2>/dev/null || true)
    printf '%s\n' "${phase:-absent}"
}

pvc_state() {
    kube -n "$1" get pvc "$PVC_NAME" -o jsonpath='{.status.phase}' 2>/dev/null || true
}

cmd_state() {
    local is_default
    is_default=$(class_default)
    [[ -n $is_default ]] || is_default=no
    echo "provisioner: $PROVISIONER_VERSION ($PROVISIONER_NAMESPACE)"
    echo "storage class: $STORAGE_CLASS, default=$is_default"
    echo "provisioner pod: $(provisioner_state)"
    kube get storageclass 2>/dev/null || echo "  no storage classes"
    local env ns state
    for env in $K0S_ENVIRONMENTS; do
        ns=$K0S_NAMESPACE_PREFIX$env
        state=$(pvc_state "$ns")
        echo "  $ns/$PVC_NAME: ${state:-absent}"
    done
}

cmd_install() {
    local tmp actual
    command -v curl >/dev/null 2>&1 || fail "curl is required to fetch the pinned manifest"
    tmp=$(mktemp)
    trap 'rm -f -- "$tmp"' RETURN
    echo "Fetching $PROVISIONER_URL"
    curl -fsSL --retry 3 --connect-timeout 15 -o "$tmp" "$PROVISIONER_URL" ||
        fail "could not fetch the provisioner manifest; check network access"
    actual=$(sha256sum "$tmp" | awk '{print $1}')
    if [[ $actual != "$PROVISIONER_SHA256" ]]; then
        fail "checksum mismatch for the provisioner manifest: expected $PROVISIONER_SHA256, got $actual"
    fi
    echo "Checksum verified: $PROVISIONER_SHA256"
    kube apply -f "$tmp"
    kube patch storageclass "$STORAGE_CLASS" --type merge \
        -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}' >/dev/null
    echo "Marked $STORAGE_CLASS as the default storage class"

    local waited=0
    while ((waited < STORAGE_WAIT)); do
        if [[ $(provisioner_state) == Running ]]; then
            echo "Provisioner is Running"
            return 0
        fi
        sleep 2
        waited=$((waited + 2))
    done
    kube -n "$PROVISIONER_NAMESPACE" get pods 2>/dev/null || true
    fail "the provisioner did not reach Running within ${STORAGE_WAIT}s"
}

cmd_check() {
    local rc=0 env ns phase endpoint
    if [[ $(class_default) == true ]]; then
        echo "storage class $STORAGE_CLASS: default"
    else
        echo "storage class $STORAGE_CLASS is not default; run the install action" >&2
        rc=1
    fi

    phase=$(provisioner_state)
    if [[ $phase == Running ]]; then
        echo "provisioner: Running"
    else
        echo "provisioner: $phase" >&2
        rc=1
    fi

    for env in $K0S_ENVIRONMENTS; do
        ns=$K0S_NAMESPACE_PREFIX$env
        phase=$(pvc_state "$ns")
        if [[ $phase == Bound ]]; then
            echo "$ns/$PVC_NAME: Bound"
        else
            echo "$ns/$PVC_NAME: ${phase:-absent}" >&2
            rc=1
            continue
        fi
        endpoint=$(bash "$repo/scripts/k0s-envs.sh" request "$env" /storage 2>/dev/null || true)
        if grep -Fq 'write+read: ok' <<<"$endpoint" && grep -Fq "data dir: /global-data" <<<"$endpoint"; then
            echo "$ns: app reads and writes /global-data"
        else
            echo "$ns: the app did not prove /global-data access" >&2
            [[ -n $endpoint ]] && printf '%s\n' "$endpoint" | sed 's/^/  /' >&2
            rc=1
        fi
    done

    if ((rc == 0)); then
        echo "Storage check passed: one Bound claim per environment, read and write proven."
        return 0
    fi
    fail "storage check failed; see the lines above."
}

cmd_teardown() {
    [[ ${K0S_STORAGE_ASSUME_YES:-no} == yes ]] ||
        fail "teardown removes the provisioner and the StorageClass; set K0S_STORAGE_ASSUME_YES=yes"
    kube delete storageclass "$STORAGE_CLASS" --ignore-not-found >/dev/null
    kube delete namespace "$PROVISIONER_NAMESPACE" --ignore-not-found --wait=false >/dev/null
    echo "Removed StorageClass $STORAGE_CLASS and namespace $PROVISIONER_NAMESPACE"
    echo "Claims and their data stay; delete the namespaces to remove them."
}

case "${1:-}" in
    state) cmd_state ;;
    install) cmd_install ;;
    check) cmd_check ;;
    teardown) cmd_teardown ;;
    *) usage; exit 2 ;;
esac
