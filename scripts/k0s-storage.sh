#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"
cd "$repo"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/k0s-storage.sh {state|install|check|install-nfs|check-nfs|teardown}

  state     Report the StorageClass, the provisioner pod, and the PVC of each
            environment, read-only.
  install   Fetch the pinned provisioner manifest, verify its SHA256, apply it,
            mark the class default, and wait for the provisioner to be Ready.
  check     Verify the class is default, the provisioner runs, every environment
            PVC is Bound, and the app reads and writes /env-data.
  install-nfs  Start an in-cluster NFS server and the NFS provisioner, then mark
               the NFS class default. This is the ReadWriteMany path.
  check-nfs    Verify the NFS server, the provisioner, and that the class is
               default. Read-only.
  teardown  Remove the provisioner and the StorageClass. Claims and data stay.

The manifest is pinned by version and by SHA256, the same way the k0s binary is.
TEXT
}

PROVISIONER_VERSION=${PROVISIONER_VERSION:-v0.0.30}
PROVISIONER_URL=${PROVISIONER_URL:-https://raw.githubusercontent.com/rancher/local-path-provisioner/$PROVISIONER_VERSION/deploy/local-path-storage.yaml}
PROVISIONER_SHA256=${PROVISIONER_SHA256:-fe682186b00400fe7e2b72bae16f63e47a56a6dcc677938c6642139ef670045e}
PROVISIONER_NAMESPACE=${PROVISIONER_NAMESPACE:-local-path-storage}
STORAGE_CLASS=${STORAGE_CLASS:-local-path}
PVC_NAME=${PVC_NAME:-env-data}
STORAGE_WAIT=${STORAGE_WAIT:-120}

# ReadWriteMany path: an in-cluster NFS server plus the sig-storage provisioner,
# pinned by version and by SHA256 per file, the same rule as the k0s binary.
NFS_NAMESPACE=${NFS_NAMESPACE:-nfs-storage}
# The export is served with fsid=0, so /exports is the NFSv4 pseudo-root and clients
# must mount `:/`. Mounting `:/exports` answers "No such file or directory".
NFS_PATH=${NFS_PATH:-/}
# Empty by default: the address is the Service ClusterIP, read after the server is
# applied. A name such as nfs-server.$NFS_NAMESPACE.svc.cluster.local does not work,
# because kubelet resolves the mount target on the node, which is outside the cluster
# DNS. Set this only to override the address deliberately.
NFS_SERVER=${NFS_SERVER:-}
NFS_PROVISIONER_VERSION=${NFS_PROVISIONER_VERSION:-v4.0.2}
NFS_DEPLOY_BASE=${NFS_DEPLOY_BASE:-https://raw.githubusercontent.com/kubernetes-sigs/nfs-subdir-external-provisioner/$NFS_PROVISIONER_VERSION/deploy}
NFS_RBAC_SHA256=${NFS_RBAC_SHA256:-2dede3c323ce3697584de3db72c10fb2dc120e93a7c509df762a20b068f861d8}
NFS_DEPLOY_SHA256=${NFS_DEPLOY_SHA256:-feeaf2044610623e83dd1f30875602bbd8631384c42416c5fec2d03293f4209d}
NFS_CLASS_SHA256=${NFS_CLASS_SHA256:-0f81c8ae36dacd87eb124c9aa5d4e9974fa82ed4a8f98927e6f81c4a4d71442c}
NFS_CLASS=${NFS_CLASS:-managed-nfs-storage}

fail() { echo "$*" >&2; return 1; }

class_default() {
    kube get storageclass "${1:-$STORAGE_CLASS}" \
        -o jsonpath='{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}' 2>/dev/null || true
}

pvc_class() {
    kube -n "$1" get pvc "$PVC_NAME" -o jsonpath='{.spec.storageClassName}' 2>/dev/null || true
}

pvc_access() {
    kube -n "$1" get pvc "$PVC_NAME" -o jsonpath='{.spec.accessModes[0]}' 2>/dev/null || true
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
    local rc=0 env ns phase endpoint class access
    # Which class is default is reported, not judged: the app's claim names its class
    # explicitly, so the default only matters for claims that do not.
    for class in "$STORAGE_CLASS" "$NFS_CLASS"; do
        if [[ $(class_default "$class") == true ]]; then
            echo "storage class $class: default"
        else
            echo "storage class $class: default=no"
        fi
    done

    phase=$(provisioner_state)
    if [[ $phase == Running ]]; then
        echo "local-path provisioner: Running"
    else
        echo "local-path provisioner: $phase" >&2
        rc=1
    fi

    phase=$(nfs_provisioner_state)
    if [[ $phase == Running ]]; then
        echo "nfs provisioner: Running"
    else
        echo "nfs provisioner: $phase" >&2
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
        class=$(pvc_class "$ns")
        access=$(pvc_access "$ns")
        if [[ $class != "$NFS_CLASS" || $access != ReadWriteMany ]]; then
            echo "$ns/$PVC_NAME is $class/$access; expected $NFS_CLASS/ReadWriteMany, which is what lets every replica share it" >&2
            rc=1
            continue
        fi
        endpoint=$(bash "$repo/scripts/k0s-envs.sh" request "$env" /storage 2>/dev/null || true)
        if grep -Fq 'write+read: ok' <<<"$endpoint" && grep -Fq 'data dir: /env-data' <<<"$endpoint"; then
            echo "$ns: app reads and writes /env-data"
        else
            echo "$ns: the app did not prove /env-data access" >&2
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

# fetch_pinned downloads one file and refuses to continue unless its SHA256 matches.
fetch_pinned() {
    local name=$1 url=$2 expected=$3 dest=$4 actual
    curl -fsSL --retry 3 --connect-timeout 15 -o "$dest" "$url" ||
        { echo "could not fetch $name from $url" >&2; return 1; }
    actual=$(sha256sum "$dest" | awk '{print $1}')
    if [[ $actual != "$expected" ]]; then
        echo "checksum mismatch for $name: expected $expected, got $actual" >&2
        return 1
    fi
    echo "verified $name ($expected)"
}

nfs_server_state() {
    local phase
    phase=$(kube -n "$NFS_NAMESPACE" get pods -l app=nfs-server \
        -o jsonpath='{.items[0].status.phase}' 2>/dev/null || true)
    printf '%s\n' "${phase:-absent}"
}

nfs_provisioner_state() {
    local phase
    phase=$(kube -n "$NFS_NAMESPACE" get pods -l app=nfs-client-provisioner \
        -o jsonpath='{.items[0].status.phase}' 2>/dev/null || true)
    printf '%s\n' "${phase:-absent}"
}

nfs_mount_helper() {
    if command -v mount.nfs >/dev/null 2>&1; then
        command -v mount.nfs
        return 0
    fi
    if [[ -x /sbin/mount.nfs ]]; then
        echo /sbin/mount.nfs
        return 0
    fi
    return 1
}

cmd_install_nfs() {
    local tmp
    command -v curl >/dev/null 2>&1 || fail "curl is required to fetch the pinned manifests"
    nfs_mount_helper >/dev/null ||
        fail "this node has no NFS mount helper; install it first: sudo apt-get install -y nfs-common"
    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' RETURN

    kube apply -f "$repo/k0s/storage/nfs-server.yaml"

    fetch_pinned rbac.yaml "$NFS_DEPLOY_BASE/rbac.yaml" "$NFS_RBAC_SHA256" "$tmp/rbac.yaml" ||
        { fail "refusing to apply the provisioner without a verified rbac.yaml"; return 1; }
    fetch_pinned deployment.yaml "$NFS_DEPLOY_BASE/deployment.yaml" "$NFS_DEPLOY_SHA256" "$tmp/deployment.yaml" ||
        { fail "refusing to apply the provisioner without a verified deployment.yaml"; return 1; }
    fetch_pinned class.yaml "$NFS_DEPLOY_BASE/class.yaml" "$NFS_CLASS_SHA256" "$tmp/class.yaml" ||
        { fail "refusing to apply the provisioner without a verified class.yaml"; return 1; }

    # Only the namespace is edited in the files. The NFS server and the path are set
    # on the Deployment afterwards with `kubectl set env`: the upstream placeholders
    # are a sample IP and path, so a textual substitution silently keeps a wrong
    # value and the mount then fails against an address that does not exist.
    sed -i "s|namespace: default|namespace: $NFS_NAMESPACE|" "$tmp/rbac.yaml" "$tmp/deployment.yaml"

    kube apply -f "$tmp/rbac.yaml"
    kube apply -f "$tmp/deployment.yaml"
    kube apply -f "$tmp/class.yaml"

    # The Service address, not its DNS name: see the NFS_SERVER note at the top.
    if [[ -z $NFS_SERVER ]]; then
        NFS_SERVER=$(kube -n "$NFS_NAMESPACE" get service nfs-server \
            -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)
        [[ -n $NFS_SERVER ]] ||
            { fail "could not read the nfs-server ClusterIP; is the Service applied?"; return 1; }
    fi

    # The server and the path live in two places in this Deployment, and both matter:
    # the env vars tell the provisioner where to create subdirectories, and the volume
    # spec is what kubelet actually mounts. Patching only the env vars leaves kubelet
    # mounting the sample address 10.3.243.101:/ifs/kubernetes, which times out.
    kube -n "$NFS_NAMESPACE" set env deployment/nfs-client-provisioner \
        "NFS_SERVER=$NFS_SERVER" "NFS_PATH=$NFS_PATH" >/dev/null
    kube -n "$NFS_NAMESPACE" patch deployment nfs-client-provisioner --type strategic \
        -p "{\"spec\":{\"template\":{\"spec\":{\"volumes\":[{\"name\":\"nfs-client-root\",\"nfs\":{\"server\":\"$NFS_SERVER\",\"path\":\"$NFS_PATH\"}}]}}}}" >/dev/null

    local applied_server applied_path applied_vol_server applied_vol_path
    applied_server=$(kube -n "$NFS_NAMESPACE" get deployment nfs-client-provisioner \
        -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="NFS_SERVER")].value}' 2>/dev/null || true)
    applied_path=$(kube -n "$NFS_NAMESPACE" get deployment nfs-client-provisioner \
        -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="NFS_PATH")].value}' 2>/dev/null || true)
    applied_vol_server=$(kube -n "$NFS_NAMESPACE" get deployment nfs-client-provisioner \
        -o jsonpath='{.spec.template.spec.volumes[0].nfs.server}' 2>/dev/null || true)
    applied_vol_path=$(kube -n "$NFS_NAMESPACE" get deployment nfs-client-provisioner \
        -o jsonpath='{.spec.template.spec.volumes[0].nfs.path}' 2>/dev/null || true)
    if [[ $applied_server != "$NFS_SERVER" || $applied_path != "$NFS_PATH" ]]; then
        fail "the provisioner env says ${applied_server:-nothing}:${applied_path:-nothing} instead of $NFS_SERVER:$NFS_PATH"
        return 1
    fi
    if [[ $applied_vol_server != "$NFS_SERVER" || $applied_vol_path != "$NFS_PATH" ]]; then
        fail "the mounted volume is ${applied_vol_server:-nothing}:${applied_vol_path:-nothing} instead of $NFS_SERVER:$NFS_PATH; kubelet mounts this, not the env vars"
        return 1
    fi
    echo "Provisioner points at $NFS_SERVER:$NFS_PATH (env and volume)"
    kube patch storageclass "$NFS_CLASS" --type merge \
        -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}' >/dev/null
    # Only one class can be the default.
    kube patch storageclass "$STORAGE_CLASS" --type merge \
        -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"false"}}}' >/dev/null 2>&1 || true
    echo "Marked $NFS_CLASS as the default storage class"

    local waited=0
    while ((waited < STORAGE_WAIT)); do
        if [[ $(nfs_server_state) == Running && $(nfs_provisioner_state) == Running ]]; then
            echo "NFS server and provisioner are Running"
            return 0
        fi
        sleep 2
        waited=$((waited + 2))
    done
    kube -n "$NFS_NAMESPACE" get pods 2>/dev/null || true
    fail "the NFS stack did not reach Running within ${STORAGE_WAIT}s"
}

cmd_check_nfs() {
    local rc=0 server provisioner is_default
    server=$(nfs_server_state)
    provisioner=$(nfs_provisioner_state)
    is_default=$(kube get storageclass "$NFS_CLASS" \
        -o jsonpath='{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}' 2>/dev/null || true)

    [[ $server == Running ]] && echo "nfs server: Running" ||
        { echo "nfs server: $server" >&2; rc=1; }
    [[ $provisioner == Running ]] && echo "nfs provisioner: Running" ||
        { echo "nfs provisioner: $provisioner" >&2; rc=1; }
    [[ $is_default == true ]] && echo "storage class $NFS_CLASS: default" ||
        { echo "storage class $NFS_CLASS: default=${is_default:-no}" >&2; rc=1; }

    if ((rc == 0)); then
        echo "NFS check passed: the ReadWriteMany path is ready."
        return 0
    fi
    fail "NFS check failed; run the install-nfs action."
}

case "${1:-}" in
    state) cmd_state ;;
    install) cmd_install ;;
    check) cmd_check ;;
    install-nfs) cmd_install_nfs ;;
    check-nfs) cmd_check_nfs ;;
    teardown) cmd_teardown ;;
    *) usage; exit 2 ;;
esac
