#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"
cd "$repo"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/k0s-world-data.sh {state|install|check}

  state     Report each world-data volume and claim, read-only.
  install   Create the per-environment directories on the NFS server, fill the server
            address into the pinned manifest, and apply one volume and one claim per
            usable environment. Production is deliberately excluded.
  check     Verify every claim is Bound and that one environment cannot name another
            environment's directory. Read-only.

world-data is the shared volume: dev, test and qa each mount the same export rooted at
their own directory. Production has no claim and no mount.
TEXT
}

# Environments that get /world-data. Production is excluded on purpose: shared writable
# space is where a bad or hostile workload reaches other environments, which is not a
# trade production should make for log or metric handoff.
WORLD_ENVIRONMENTS=${WORLD_ENVIRONMENTS:-"dev test qa"}
WORLD_MANIFEST=${WORLD_MANIFEST:-$repo/k0s/world-data/assets.yaml}
NFS_SERVER_NAME=nfs-server
# Same namespace the install-nfs action uses; kept here so this workflow can read the
# Service address without sourcing the whole storage workflow.
NFS_NAMESPACE=${NFS_NAMESPACE:-nfs-storage}
STORAGE_WAIT=${STORAGE_WAIT:-120}

fail() {
    echo "$1" >&2
    return 1
}
nfs_server_ip() {
    kube -n "$NFS_NAMESPACE" get service "$NFS_SERVER_NAME" \
        -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true
}

pv_state() {
    kube get pv "world-data-$1" -o jsonpath='{.status.phase}' 2>/dev/null || true
}

pvc_state() {
    kube -n "$K0S_NAMESPACE_PREFIX$1" get pvc world-data \
        -o jsonpath='{.status.phase}' 2>/dev/null || true
}

cmd_state() {
    local env
    for env in $WORLD_ENVIRONMENTS; do
        echo "world-data-$env: pv=$(pv_state "$env" || true) claim=$(pvc_state "$env" || true)"
    done
    echo "production: no world-data volume by design"
}

cmd_install() {
    local ip tmp env
    local directories=()
    require_cluster || return 1

    ip=$(nfs_server_ip)
    [[ -n $ip ]] ||
        { fail "no nfs-server Service in $NFS_NAMESPACE; run k0s:storage:install-nfs first"; return 1; }

    # The export root is /exports; the manifests name /world/<env>, so the directory the
    # server must have is /exports/world/<env>.
    for env in $WORLD_ENVIRONMENTS; do
        directories+=("/exports/world/$env")
    done
    kube -n "$NFS_NAMESPACE" exec deployment/nfs-server -- mkdir -p "${directories[@]}" >/dev/null ||
        { fail "could not create ${directories[*]} on the NFS server"; return 1; }
    echo "created ${directories[*]} on the NFS server"

    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' RETURN
    sed "s|__NFS_SERVER__|$ip|g" "$WORLD_MANIFEST" >"$tmp/assets.yaml"
    if grep -Fq '__NFS_SERVER__' "$tmp/assets.yaml"; then
        fail "the manifest still carries the address placeholder after substitution"
        return 1
    fi
    kube apply -f "$tmp/assets.yaml" >/dev/null
    echo "applied world-data volumes and claims for $WORLD_ENVIRONMENTS"

    local waited=0
    while ((waited < STORAGE_WAIT)); do
        local pending=0
        for env in $WORLD_ENVIRONMENTS; do
            [[ $(pvc_state "$env") == Bound ]] || pending=1
        done
        if ((pending == 0)); then
            echo "every world-data claim is Bound"
            echo "deploy the environments so the pods mount them: make k0s-envs-deploy"
            return 0
        fi
        sleep 2
        waited=$((waited + 2))
    done
    cmd_state >&2
    fail "not every world-data claim reached Bound within ${STORAGE_WAIT}s"
}

cmd_check() {
    local rc=0 env phase marker
    for env in $WORLD_ENVIRONMENTS; do
        phase=$(pv_state "$env")
        if [[ $phase == Bound ]]; then
            echo "world-data-$env: pv Bound"
        else
            echo "world-data-$env: pv ${phase:-absent}" >&2
            rc=1
        fi
        phase=$(pvc_state "$env")
        if [[ $phase == Bound ]]; then
            echo "$K0S_NAMESPACE_PREFIX$env/world-data: Bound"
        else
            echo "$K0S_NAMESPACE_PREFIX$env/world-data: ${phase:-absent}" >&2
            rc=1
        fi
    done

    # Isolation is an observable fact, not a claim: a marker written inside one
    # environment must exist in that environment's directory on the server and must not
    # exist in any other environment's directory.
    if [[ $(pvc_state dev) == Bound ]]; then
        marker="world-data-check-$$"
        if kube -n "$K0S_NAMESPACE_PREFIX"dev exec deployment/joke-app -- \
            sh -c "printf '%s' '$marker' > /world-data/$marker" >/dev/null 2>&1; then
            if kube -n "$NFS_NAMESPACE" exec deployment/nfs-server -- \
                test -f "/exports/world/dev/$marker" >/dev/null 2>&1; then
                echo "dev wrote $marker into /exports/world/dev"
            else
                echo "dev wrote through /world-data but the server has no /exports/world/dev/$marker" >&2
                rc=1
            fi
            for env in $WORLD_ENVIRONMENTS; do
                [[ $env == dev ]] && continue
                if kube -n "$NFS_NAMESPACE" exec deployment/nfs-server -- \
                    test -f "/exports/world/$env/$marker" >/dev/null 2>&1; then
                    echo "dev's marker is visible in $env; the environments are not isolated" >&2
                    rc=1
                fi
            done
            kube -n "$NFS_NAMESPACE" exec deployment/nfs-server -- \
                rm -f "/exports/world/dev/$marker" >/dev/null 2>&1 || true
        else
            echo "could not write through the dev pods; deploy them first" >&2
            rc=1
        fi
    fi

    if ((rc == 0)); then
        echo "world-data check passed: one volume per environment, isolated by path."
        return 0
    fi
    fail "world-data check failed; see the lines above."
}

action=${1:-}
case "$action" in
    state) cmd_state ;;
    install) cmd_install ;;
    check) cmd_check ;;
    -h|--help) usage ;;
    *) usage; exit 2 ;;
esac
