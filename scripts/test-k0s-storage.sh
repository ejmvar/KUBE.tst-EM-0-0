#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export CALLS="$scratch/calls"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin"
: >"$CALLS"
cases=0

# kubectl answers each shape the storage workflow asks for.
cat >"$scratch/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
args="$*"
case "$args" in
    *'get storageclass'*'jsonpath='*'is-default-class'*) printf '%s' "${STUB_CLASS_DEFAULT-true}" ;;
    *'get storageclass'*) printf 'NAME          PROVISIONER\nlocal-path    rancher.io/local-path\n' ;;
    *'get pods'*'local-path-provisioner'*) printf '%s' "${STUB_PROVISIONER:-Running}" ;;
    *'get pods'*'app=nfs-server'*) printf '%s' "${STUB_NFS_SERVER:-Running}" ;;
    *'set env deployment/nfs-client-provisioner'*) exit 0 ;;
    *'get service nfs-server'*) printf '10.101.176.79' ;;
    *'patch deployment nfs-client-provisioner'*) exit 0 ;;
    *'get deployment nfs-client-provisioner'*'NFS_SERVER'*) printf '10.101.176.79' ;;
    *'get deployment nfs-client-provisioner'*'NFS_PATH'*) printf '/' ;;
    *'get deployment nfs-client-provisioner'*'.volumes[0].nfs.server'*) printf '%s' "${STUB_VOLUME_SERVER:-10.101.176.79}" ;;
    *'get deployment nfs-client-provisioner'*'.volumes[0].nfs.path'*) printf '%s' "${STUB_VOLUME_PATH:-/}" ;;
    *'get pods'*'nfs-client-provisioner'*) printf '%s' "${STUB_NFS_PROVISIONER:-Running}" ;;
    *'get pvc'*'storageClassName'*) printf '%s' "${STUB_PVC_CLASS:-managed-nfs-storage}" ;;
    *'get pvc'*'accessModes'*) printf '%s' "${STUB_PVC_ACCESS:-ReadWriteMany}" ;;
    *'get pvc '*jsonpath=*) printf '%s' "${STUB_PVC:-Bound}" ;;
    *'cluster-info'*) printf 'Kubernetes control plane is running\n' ;;
    *'exec deployment/joke-app'*)
        printf 'data dir: %s\n' "${STUB_DATA_DIR:-/env-data}"
        if [[ ${STUB_ACCESS:-ok} == ok ]]; then
            printf 'write+read: ok (joke-app-abc 2026-12-12T00:00:00Z)\n'
        else
            printf 'write+read: failed (Read-only file system)\n'
        fi
        ;;
    *'get nodes'*) printf 'lab-k0s Ready control-plane\n' ;;
    *'wait --for=condition=Ready'*) exit 0 ;;
esac
exit 0
STUB

# curl serves a manifest whose checksum the test controls.
cat >"$scratch/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >>"$CALLS"
url="$*"
while (($#)); do
    case "$1" in
        -o) shift; target=$1 ;;
    esac
    shift
done
case "$url" in
    *rbac.yaml*) printf '%s\n' "$STUB_NFS_RBAC" >"${target:?}" ;;
    *deployment.yaml*) printf '%s\n' "$STUB_NFS_DEPLOY" >"${target:?}" ;;
    *class.yaml*) printf '%s\n' "$STUB_NFS_CLASS" >"${target:?}" ;;
    *) printf '%s\n' "$STUB_MANIFEST" >"${target:?}" ;;
esac
exit 0
STUB
printf '#!/usr/bin/env bash\nexit 0\n' >"$scratch/bin/mount.nfs"
chmod +x "$scratch/bin/"*

export K0S_ENVIRONMENTS='dev'
export K0S_NAMESPACE_PREFIX='em-'
export STORAGE_WAIT=2
# k0s-envs.sh request refuses without a kubeconfig file, so the test provides one.
export K0S_KUBECONFIG="$scratch/admin.conf"
: >"$K0S_KUBECONFIG"
export STUB_MANIFEST='apiVersion: v1
kind: List
items: []
'
export PROVISIONER_SHA256
PROVISIONER_SHA256=$(printf '%s\n' "$STUB_MANIFEST" | sha256sum | awk '{print $1}')


# NFS fixtures: the deployment keeps the upstream placeholders and namespace so the
# substitution path is exercised, not bypassed.
export STUB_NFS_RBAC='kind: ClusterRole
metadata:
  namespace: default
'
export STUB_NFS_DEPLOY='kind: Deployment
metadata:
  namespace: default
spec:
  template:
    spec:
      containers:
        - env:
            - name: NFS_SERVER
              value: <YOUR_NFS_SERVER_IP>
            - name: NFS_PATH
              value: <YOUR_NFS_PATH>
'
export STUB_NFS_CLASS='kind: StorageClass
metadata:
  name: managed-nfs-storage
'
export NFS_RBAC_SHA256 NFS_DEPLOY_SHA256 NFS_CLASS_SHA256
NFS_RBAC_SHA256=$(printf '%s\n' "$STUB_NFS_RBAC" | sha256sum | awk '{print $1}')
NFS_DEPLOY_SHA256=$(printf '%s\n' "$STUB_NFS_DEPLOY" | sha256sum | awk '{print $1}')
NFS_CLASS_SHA256=$(printf '%s\n' "$STUB_NFS_CLASS" | sha256sum | awk '{print $1}')
export NFS_NAMESPACE=nfs-storage
export NFS_CLASS=managed-nfs-storage

run() { bash "$repo/scripts/k0s-storage.sh" "$@"; }
reset() {
    : >"$CALLS"
    export STUB_CLASS_DEFAULT=true STUB_PROVISIONER=Running STUB_PVC=Bound
    # Exported once so a later `STUB_X=value run ...` prefix reaches the stubs.
    export STUB_NFS_SERVER=Running STUB_NFS_PROVISIONER=Running
}

# 1. state is read-only: no apply, patch, or delete leaves it.
reset
run state >"$scratch/out"
grep -Fq 'storage class: local-path, default=true' "$scratch/out"
grep -Fq 'provisioner pod: Running' "$scratch/out"
grep -Fq 'em-dev/env-data: Bound' "$scratch/out"
if grep -Eq 'kubectl .*(apply|patch|delete|create) ' "$CALLS"; then
    echo 'state must not change anything' >&2
    exit 1
fi
cases=$((cases + 1))

# 1b. With no class at all, state says default=no instead of leaving it blank.
reset
STUB_CLASS_DEFAULT='' run state >"$scratch/out"
grep -Fq 'storage class: local-path, default=no' "$scratch/out"
cases=$((cases + 1))

# 2. install refuses a manifest whose checksum does not match, before applying it.
reset
if PROVISIONER_SHA256=0000000000000000000000000000000000000000000000000000000000000000 \
    run install >"$scratch/out" 2>&1; then
    echo 'install must refuse a checksum mismatch' >&2
    exit 1
fi
grep -Fq 'checksum mismatch' "$scratch/out"
if grep -Fq 'apply' "$CALLS"; then
    echo 'install must not apply an unverified manifest' >&2
    exit 1
fi
cases=$((cases + 1))

# 3. install applies the verified manifest and marks the class default.
reset
run install >"$scratch/out"
grep -Fq 'Checksum verified' "$scratch/out"
grep -Fq 'apply -f' "$CALLS"
grep -Fq 'is-default-class' "$CALLS"
grep -Fq 'Provisioner is Running' "$scratch/out"
cases=$((cases + 1))

# 4. install fails when the provisioner never reaches Running.
reset
if STUB_PROVISIONER=Pending run install >"$scratch/out" 2>&1; then
    echo 'install must fail when the provisioner stays Pending' >&2
    exit 1
fi
grep -Fq 'did not reach Running' "$scratch/out"
cases=$((cases + 1))

# 5. check passes when the claim is Bound and the app proves read and write.
reset
run check >"$scratch/out"
grep -Fq 'em-dev/env-data: Bound' "$scratch/out"
grep -Fq 'app reads and writes /env-data' "$scratch/out"
grep -Fq 'Storage check passed' "$scratch/out"
cases=$((cases + 1))

# 6. check fails when the claim is not Bound.
reset
if STUB_PVC=Pending run check >"$scratch/out" 2>&1; then
    echo 'check must fail on an unbound claim' >&2
    exit 1
fi
grep -Fq 'em-dev/env-data: Pending' "$scratch/out"
cases=$((cases + 1))

# 7. check fails when the app cannot prove access, even with a Bound claim.
reset
if STUB_ACCESS=fail run check >"$scratch/out" 2>&1; then
    echo 'check must fail when write access is not proven' >&2
    exit 1
fi
grep -Fq 'did not prove /env-data access' "$scratch/out"
cases=$((cases + 1))

# 8. check reports a class that is not the default, and still passes: the claim names
# its own class, so the default only affects claims that do not.
reset
STUB_CLASS_DEFAULT=false run check >"$scratch/out" 2>&1 || {
    echo 'check must not fail only because no class is default' >&2
    exit 1
}
grep -Fq 'storage class local-path: default=no' "$scratch/out"
grep -Fq 'Storage check passed' "$scratch/out"
cases=$((cases + 1))

# 8b. check fails when the claim is not the ReadWriteMany one, because that is the
# property the whole layout depends on.
reset
if STUB_PVC_CLASS=local-path STUB_PVC_ACCESS=ReadWriteOnce run check >"$scratch/out" 2>&1; then
    echo 'check must fail when the claim is not NFS-backed ReadWriteMany' >&2
    exit 1
fi
grep -Fq 'expected managed-nfs-storage/ReadWriteMany' "$scratch/out"
cases=$((cases + 1))

# 9. teardown refuses without the explicit confirmation and deletes nothing.
reset
if run teardown >"$scratch/out" 2>&1; then
    echo 'teardown must refuse without K0S_STORAGE_ASSUME_YES' >&2
    exit 1
fi
grep -Fq 'K0S_STORAGE_ASSUME_YES=yes' "$scratch/out"
if grep -Fq 'delete' "$CALLS"; then
    echo 'teardown must not delete without confirmation' >&2
    exit 1
fi
cases=$((cases + 1))

# 10. teardown removes the class and the provisioner namespace only.
reset
K0S_STORAGE_ASSUME_YES=yes run teardown >"$scratch/out"
grep -Fq 'delete storageclass local-path' "$CALLS"
grep -Fq 'delete namespace local-path-storage' "$CALLS"
grep -Fq 'Claims and their data stay' "$scratch/out"
cases=$((cases + 1))

# 11. an unknown action prints usage and exits 2.
reset
if run nonsense >"$scratch/out" 2>&1; then
    echo 'an unknown action must fail' >&2
    exit 1
fi
grep -Fq 'Usage: bash scripts/k0s-storage.sh' "$scratch/out"
test ! -s "$CALLS"
cases=$((cases + 1))

# 13. install-nfs refuses when a pinned file does not match its checksum.
reset
if NFS_RBAC_SHA256=0000000000000000000000000000000000000000000000000000000000000000 \
    run install-nfs >"$scratch/out" 2>&1; then
    echo 'install-nfs must refuse a checksum mismatch' >&2
    exit 1
fi
grep -Fq 'checksum mismatch for rbac.yaml' "$scratch/out"
if grep -Eq 'kubectl .*apply -f .*deployment' "$CALLS"; then
    echo 'install-nfs must not apply the provisioner after a failed check' >&2
    exit 1
fi
cases=$((cases + 1))

# 14. install-nfs applies the NFS server, substitutes the placeholders, marks the
#     class default, and waits for both pods.
reset
run install-nfs >"$scratch/out"
grep -Fq 'verified rbac.yaml' "$scratch/out"
grep -Fq 'apply -f ' "$CALLS"
grep -Fq 'nfs-server.yaml' "$CALLS"
grep -Fq 'is-default-class' "$CALLS"
grep -Fq "NFS server and provisioner are Running" "$scratch/out"
grep -Fq 'Marked managed-nfs-storage as the default storage class' "$scratch/out"
grep -Fq 'Provisioner points at 10.101.176.79:/ (env and volume)' "$scratch/out"
grep -Fq 'set env deployment/nfs-client-provisioner' "$CALLS"
cases=$((cases + 1))

# 14b. install-nfs refuses on a node without the NFS mount helper. The stub helper
# lives in $scratch/bin, so a PATH without it models the missing package honestly.
reset
if PATH=/usr/bin:/bin bash "$repo/scripts/k0s-storage.sh" install-nfs >"$scratch/out" 2>&1; then
    echo 'install-nfs must refuse without mount.nfs' >&2
    exit 1
fi
grep -Fq 'no NFS mount helper' "$scratch/out"
grep -Fq 'apt-get install -y nfs-common' "$scratch/out"
cases=$((cases + 1))

# 14c. install-nfs fails when the env vars are right but the mounted volume still
# carries the upstream sample, which is exactly how the live cluster failed: kubelet
# mounts the volume spec, so a green env readback proves nothing about the mount.
reset
export STUB_NFS_SERVER=Running STUB_NFS_PROVISIONER=Running
export STUB_VOLUME_SERVER=10.3.243.101 STUB_VOLUME_PATH=/ifs/kubernetes
if run install-nfs >"$scratch/out" 2>&1; then
    echo 'install-nfs must refuse a volume that still points at the sample address' >&2
    exit 1
fi
grep -Fq 'the mounted volume is 10.3.243.101:/ifs/kubernetes' "$scratch/out"
grep -Fq 'kubelet mounts this, not the env vars' "$scratch/out"
cases=$((cases + 1))
unset STUB_VOLUME_SERVER STUB_VOLUME_PATH

# 15. install-nfs fails when the stack never reaches Running.
reset
if STUB_NFS_PROVISIONER=Pending run install-nfs >"$scratch/out" 2>&1; then
    echo 'install-nfs must fail when the provisioner stays Pending' >&2
    exit 1
fi
grep -Fq 'the NFS stack did not reach Running within' "$scratch/out"
cases=$((cases + 1))

# 16. check-nfs passes when the server, the provisioner and the default all hold.
reset
run check-nfs >"$scratch/out"
grep -Fq 'nfs server: Running' "$scratch/out"
grep -Fq 'nfs provisioner: Running' "$scratch/out"
grep -Fq 'NFS check passed' "$scratch/out"
cases=$((cases + 1))

# 17. check-nfs fails when the NFS server is absent.
reset
if STUB_NFS_SERVER=absent run check-nfs >"$scratch/out" 2>&1; then
    echo 'check-nfs must fail without an NFS server' >&2
    exit 1
fi
grep -Fq 'nfs server: absent' "$scratch/out"
cases=$((cases + 1))

echo "$cases k0s storage cases passed"
