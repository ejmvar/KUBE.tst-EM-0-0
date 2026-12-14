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
    *'get pvc '*jsonpath=*) printf '%s' "${STUB_PVC:-Bound}" ;;
    *'cluster-info'*) printf 'Kubernetes control plane is running\n' ;;
    *'exec deployment/joke-app'*)
        printf 'data dir: %s\n' "${STUB_DATA_DIR:-/global-data}"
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
while (($#)); do
    case "$1" in
        -o) shift; target=$1 ;;
    esac
    shift
done
printf '%s\n' "${STUB_MANIFEST}" >"${target:?}"
exit 0
STUB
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

run() { bash "$repo/scripts/k0s-storage.sh" "$@"; }
reset() {
    : >"$CALLS"
    export STUB_CLASS_DEFAULT=true STUB_PROVISIONER=Running STUB_PVC=Bound
}

# 1. state is read-only: no apply, patch, or delete leaves it.
reset
run state >"$scratch/out"
grep -Fq 'storage class: local-path, default=true' "$scratch/out"
grep -Fq 'provisioner pod: Running' "$scratch/out"
grep -Fq 'em-dev/global-data: Bound' "$scratch/out"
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
grep -Fq 'em-dev/global-data: Bound' "$scratch/out"
grep -Fq 'app reads and writes /global-data' "$scratch/out"
grep -Fq 'Storage check passed' "$scratch/out"
cases=$((cases + 1))

# 6. check fails when the claim is not Bound.
reset
if STUB_PVC=Pending run check >"$scratch/out" 2>&1; then
    echo 'check must fail on an unbound claim' >&2
    exit 1
fi
grep -Fq 'em-dev/global-data: Pending' "$scratch/out"
cases=$((cases + 1))

# 7. check fails when the app cannot prove access, even with a Bound claim.
reset
if STUB_ACCESS=fail run check >"$scratch/out" 2>&1; then
    echo 'check must fail when write access is not proven' >&2
    exit 1
fi
grep -Fq 'did not prove /global-data access' "$scratch/out"
cases=$((cases + 1))

# 8. check fails when the class is not the default one.
reset
if STUB_CLASS_DEFAULT=false run check >"$scratch/out" 2>&1; then
    echo 'check must fail when the class is not default' >&2
    exit 1
fi
grep -Fq 'is not default' "$scratch/out"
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

echo "$cases k0s storage cases passed"
