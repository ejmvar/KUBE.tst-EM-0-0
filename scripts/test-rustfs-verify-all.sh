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

# The kubectl stub answers the two credential shapes the wrapper reads, with fixed base64
# values so the decode has real input. STUB_MISSING_ENV hides one environment's key.
cat >"$scratch/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
args="$*"
case "$args" in
    *'access-key'*)
        if [[ $args == *rustfs-root* ]]; then
            printf 'cm9vdGFr'
        elif [[ ${STUB_MISSING_ENV:-none} != none ]] && [[ $args == *"$STUB_MISSING_ENV"* ]]; then
            exit 0
        else
            printf 'd3JpdGVyYWs='
        fi ;;
    *'secret-key'*) printf 'c2VjcmV0c2VjcmV0' ;;
esac
exit 0
STUB

# The fake server: a write succeeds, everything a writer must not do answers 403.
cat >"$scratch/bin/curl" <<'STUB'
#!/usr/bin/env bash
args="$*"
case "$args" in
    *'-X DELETE'*) printf '204' ;;
    *'cross-'*) printf '%s' "${STUB_CROSS:-403}" ;;
    *'-X PUT'*) printf '%s' "${STUB_WRITE:-200}" ;;
    *'-X GET'*'probe-'*) printf '%s' "${STUB_GET:-403}" ;;
    *'-X GET'*) printf '%s' "${STUB_LIST:-403}" ;;
    *) printf '403' ;;
esac
STUB
chmod +x "$scratch/bin/kubectl" "$scratch/bin/curl"

run() {
    : >"$CALLS"
    RUSTFS_ENDPOINT=https://example.invalid bash "$repo/scripts/rustfs-verify-all-envs.sh"
}

# 1. every environment is checked, and the run names all of them.
if ! run >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'the all-environment run must pass when every key is enforced' >&2
    exit 1
fi
for env in dev test qa prod; do
    grep -Fq -- "--- $env" "$scratch/out"
done
grep -Fq 'Permission model holds for all 4 environments: dev test qa prod' "$scratch/out"
cases=$((cases + 1))

# 2. one broken environment fails the whole run: a partial pass is the failure mode this
# wrapper exists to prevent.
if STUB_GET=200 run >"$scratch/out" 2>&1; then
    echo 'the run must fail when any environment is not enforced' >&2
    exit 1
fi
grep -Fq 'At least one environment failed' "$scratch/out"
cases=$((cases + 1))

# 3. a missing key is a failure with a named cause, not a silent skip.
if STUB_MISSING_ENV=em-qa run >"$scratch/out" 2>&1; then
    echo 'the run must fail when an environment has no key' >&2
    exit 1
fi
grep -Fq 'qa: no write-only key in em-qa; run the keys action' "$scratch/out"
cases=$((cases + 1))

# 4. usage without an endpoint prints the guide and touches nothing.
: >"$CALLS"
if bash "$repo/scripts/rustfs-verify-all-envs.sh" >"$scratch/out" 2>&1; then
    echo 'the script must refuse without an endpoint' >&2
    exit 1
fi
grep -Fq 'Usage: RUSTFS_ENDPOINT=' "$scratch/out"
if [[ -s $CALLS ]]; then
    echo 'usage must not reach the cluster' >&2
    exit 1
fi
cases=$((cases + 1))

echo "$cases rustfs verify-all cases passed"
