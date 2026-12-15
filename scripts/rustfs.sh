#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"
cd "$repo"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/rustfs.sh {state|install|check}

  state     Report the RustFS namespace, pod and services, read-only.
  install   Create the data directory with the runtime owner, generate the root
            credentials if they do not exist, apply the pinned manifest, and wait for
            the pod to be Ready.
  check     Verify the pod is Ready and that the S3 API answers, read-only.
TEXT
}

RUSTFS_NAMESPACE=${RUSTFS_NAMESPACE:-rustfs}
RUSTFS_MANIFEST=${RUSTFS_MANIFEST:-$repo/k0s/object-storage/rustfs.yaml}
RUSTFS_NODE_PORT=${RUSTFS_NODE_PORT:-30900}
# The container runs as this identity; the data directory must belong to it before the
# pod starts, because fsGroup does nothing on an NFS volume.
RUSTFS_UID=${RUSTFS_UID:-10001}
RUSTFS_WAIT=${RUSTFS_WAIT:-120}
NFS_NAMESPACE=${NFS_NAMESPACE:-nfs-storage}
NFS_SERVER_NAME=nfs-server

fail() {
    echo "$1" >&2
    return 1
}

nfs_server_ip() {
    kube -n "$NFS_NAMESPACE" get service "$NFS_SERVER_NAME" \
        -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true
}

rustfs_phase() {
    kube -n "$RUSTFS_NAMESPACE" get pods -l app=rustfs \
        -o jsonpath='{.items[0].status.phase}' 2>/dev/null || true
}

cmd_state() {
    local ip
    echo "namespace: $RUSTFS_NAMESPACE"
    echo "pod: $(rustfs_phase || true)"
    ip=$(nfs_server_ip)
    echo "nfs server: ${ip:-absent}"
    kube -n "$RUSTFS_NAMESPACE" get service 2>/dev/null | sed 's/^/  /' || true
}

cmd_install() {
    local ip tmp
    require_cluster || return 1

    ip=$(nfs_server_ip)
    [[ -n $ip ]] ||
        { fail "no nfs-server Service in $NFS_NAMESPACE; run k0s:storage:install-nfs first"; return 1; }

    kube create namespace "$RUSTFS_NAMESPACE" --dry-run=client -o yaml |
        kube apply -f - >/dev/null

    # The directory has to exist, and belong to the runtime user, before the pod starts.
    # A dynamically provisioned directory is owned by root, which this container cannot
    # write to, and fsGroup cannot fix it on NFS.
    kube -n "$NFS_NAMESPACE" exec deployment/nfs-server -- \
        sh -c "mkdir -p /exports/rustfs && chown -R $RUSTFS_UID:$RUSTFS_UID /exports/rustfs" >/dev/null ||
        { fail "could not prepare /exports/rustfs for uid $RUSTFS_UID on the NFS server"; return 1; }
    echo "prepared /exports/rustfs owned by $RUSTFS_UID:$RUSTFS_UID"

    # Credentials are generated here and never written to the repository. The default
    # rustfsadmin:rustfsadmin pair the image accepts would be a published password.
    if kube -n "$RUSTFS_NAMESPACE" get secret rustfs-root >/dev/null 2>&1; then
        echo "root credentials already exist; left unchanged"
    else
        kube -n "$RUSTFS_NAMESPACE" create secret generic rustfs-root \
            --from-literal=access-key="rustfs-$(openssl rand -hex 6)" \
            --from-literal=secret-key="$(openssl rand -hex 20)" >/dev/null
        echo "generated root credentials in secret rustfs-root"
    fi

    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' RETURN
    sed "s|__NFS_SERVER__|$ip|g" "$RUSTFS_MANIFEST" >"$tmp/rustfs.yaml"
    if grep -Fq '__NFS_SERVER__' "$tmp/rustfs.yaml"; then
        fail "the manifest still carries the address placeholder after substitution"
        return 1
    fi
    kube apply -f "$tmp/rustfs.yaml" >/dev/null
    echo "applied RustFS in $RUSTFS_NAMESPACE"

    local waited=0
    while ((waited < RUSTFS_WAIT)); do
        if kube -n "$RUSTFS_NAMESPACE" wait --for=condition=Ready pod -l app=rustfs \
            --timeout=10s >/dev/null 2>&1; then
            echo "RustFS pod is Ready"
            echo "S3: http://<node>:${RUSTFS_NODE_PORT}  console: http://<node>:30901"
            return 0
        fi
        sleep 3
        waited=$((waited + 3))
    done
    kube -n "$RUSTFS_NAMESPACE" get pods 2>/dev/null || true
    kube -n "$RUSTFS_NAMESPACE" describe pod -l app=rustfs 2>/dev/null |
        sed -n '/Events:/,$p' | tail -8 >&2 || true
    fail "RustFS did not become Ready within ${RUSTFS_WAIT}s"
}

cmd_check() {
    local rc=0 phase code
    phase=$(rustfs_phase)
    if [[ $phase == Running ]]; then
        echo "pod: Running"
    else
        echo "pod: ${phase:-absent}" >&2
        rc=1
    fi

    # Ask the S3 API for a bucket list without credentials. An authenticated answer is
    # 403, which proves the server is answering and refusing; a 200 would mean the store
    # is open, and silence means nothing is listening.
    code=$(kube -n "$RUSTFS_NAMESPACE" exec deployment/rustfs -- \
        sh -c "curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:9000/" 2>/dev/null || true)
    case "$code" in
        403) echo "S3 API: answering and refusing anonymous requests (403)" ;;
        200) echo "S3 API: answering but allowing anonymous access (200)" >&2; rc=1 ;;
        *) echo "S3 API: no usable answer (${code:-none})" >&2; rc=1 ;;
    esac

    if ((rc == 0)); then
        echo "RustFS check passed."
        return 0
    fi
    fail "RustFS check failed; see the lines above."
}

action=${1:-}
case "$action" in
    state) cmd_state ;;
    install) cmd_install ;;
    check) cmd_check ;;
    -h|--help) usage ;;
    *) usage; exit 2 ;;
esac
