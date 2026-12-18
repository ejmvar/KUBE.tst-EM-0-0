#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export SCRATCH_DIR="$scratch"
export CALLS="$scratch/calls"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin"
: >"$CALLS"
cases=0

# The stub answers one bucket listing and one df, because that is all the report asks for.
# STUB_AGE decides whether the object is five minutes old or ten days old, which is what
# separates a growing bucket from a quiet one.
# The kubectl stub runs what follows `--` for real, so the awk pipeline inside the pod is
# exercised instead of imitated: a test that merely returns "1 1024 ..." would prove the
# formatting and nothing about the date windows. The fake curl supplies the listing.
cat >"$scratch/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
args="$*"
case "$args" in
    *'cluster-info'*) printf 'Kubernetes control plane is running\n' ;;
    *'get secret'*'access-key'*)
        if [[ ${STUB_NO_SUPERVISOR:-no} == yes ]]; then exit 0; fi
        printf 'c3VwZXJ2aXNvcmFr' ;;
    *'get secret'*'secret-key'*) printf 'c2VjcmV0c2VjcmV0' ;;
    *'exec deployment/nfs-server'*'df -B1 /exports')
        if [[ ${STUB_NO_DF:-no} == yes ]]; then exit 1; fi
        printf 'Filesystem 1B-blocks Used Available Use%% Mounted on\n'
        printf '/dev/x 39847936 10737418 27500000 27%% /exports\n'
        ;;
    *'exec deployment/rustfs'*)
        while (($#)) && [[ $1 != -- ]]; do shift; done
        shift
        exec "$@" ;;
esac
exit 0
STUB

cat >"$scratch/bin/curl" <<'STUB'
#!/usr/bin/env bash
case "${STUB_AGE:-fresh}" in
    fresh) when=$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%S.000Z) ;;
    *) when=$(date -u -d '-10 days' +%Y-%m-%dT%H:%M:%S.000Z) ;;
esac
printf '<ListBucketResult><Contents><Key>a.txt</Key><LastModified>%s</LastModified><Size>1024</Size></Contents></ListBucketResult>' "$when"
STUB
chmod +x "$scratch/bin/kubectl" "$scratch/bin/curl"
export K0S_KUBECONFIG="$scratch/admin.conf"
printf 'clusters: []\n' >"$K0S_KUBECONFIG"

run() {
    : >"$CALLS"
    bash "$repo/scripts/rustfs-report.sh"
}

# 1. a fresh object counts in every window, and the row names the environment.
if ! run >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'the report must succeed with a supervisor key and a listing' >&2
    exit 1
fi
grep -Eq '^dev +1 +1 KiB +1 KiB +1 KiB +1 KiB' "$scratch/out"
grep -Fq 'total stored: 4 KiB' "$scratch/out"
cases=$((cases + 1))

# 2. an object from ten days ago is stored but is not growth: this is the difference the
# report exists to make visible.
if ! STUB_AGE=old run >"$scratch/out" 2>&1; then
    echo 'the report must succeed for old objects too' >&2
    exit 1
fi
grep -Eq '^dev +1 +1 KiB +0 B +0 B +0 B' "$scratch/out"
cases=$((cases + 1))

# 3. the shared export is reported with its percentage, because that is the capacity every
# environment competes for.
grep -Fq 'shared export: 10 MiB used, 26 MiB free of 38 MiB' "$scratch/out"
grep -Fq 'shared export is 26% full; every environment shares this capacity' "$scratch/out"
cases=$((cases + 1))

# 4. without the supervisor key there is nothing to read with, and the message says which
# action creates it.
if STUB_NO_SUPERVISOR=yes run >"$scratch/out" 2>&1; then
    echo 'the report must refuse without a supervisor key' >&2
    exit 1
fi
grep -Fq 'no supervisor key in rustfs; run the keys action first' "$scratch/out"
cases=$((cases + 1))

# 5. an unreachable nfs-server costs the capacity line, not the whole report.
if ! STUB_NO_DF=yes run >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'the report must still print buckets when the export is unreachable' >&2
    exit 1
fi
grep -Fq 'total stored: 4 KiB' "$scratch/out"
grep -Fq 'shared export: capacity unavailable' "$scratch/out"
cases=$((cases + 1))

echo "$cases rustfs report cases passed"
