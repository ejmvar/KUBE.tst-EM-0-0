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

# The stub answers the shapes rustfs.sh asks for. Every answer is a status code because
# that is all the workflow parses, and each override exists so one test can break one
# fact without breaking the rest.
cat >"$scratch/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
args="$*"
case "$args" in
    *'cluster-info'*) printf 'Kubernetes control plane is running\n' ;;
    *'get pods'*'app=rustfs'*jsonpath*) printf '%s' "${STUB_RUSTFS_PHASE:-Running}" ;;
    *'get service nfs-server'*jsonpath*) printf '10.101.176.79' ;;
    *'get secret'*'access-key'*)
        # base64, because the workflow decodes it: rustfs-root always exists, and the
        # per-environment keys exist only when the test says so.
        case "$args" in
            *rustfs-root*) printf 'cm9vdGFr' ;;
            *) printf '%s' "${STUB_SECRET_PRESENT:+d3JpdGVyYWs=}" ;;
        esac ;;
    *'get secret'*'secret-key'*) printf 'c2VjcmV0c2VjcmV0' ;;
    *'create secret'*) exit 0 ;;
    *'apply -f -'*) exit 0 ;;
    *'exec deployment/nfs-server'*) exit 0 ;;
    *'wait --for=condition=Ready'*) exit 0 ;;
    *'add-user'*) printf '200 ' ;;
    *'add-canned-policy'*) printf '200 ' ;;
    *'policy/attach'*) printf '200 ' ;;
    *'exec deployment/rustfs'*)
        # Every admin or probe call carries a path in P=; only the anonymous health probe
        # does not. Matching on that first is what keeps the health probe from swallowing
        # every other answer.
        case "$args" in
            *'P='*)
                case "$args" in
                    *'cross-'*) printf '%s' "${STUB_CROSS:-403}" ;;
                    *'M=POST'*) printf '200 ' ;;
                    # A lifecycle PUT carries the document in LC=; remember the window so the
                    # read-back can answer with what was actually applied.
                    *'lifecycle'*)
                        printf '200 '
                        printf '%s' "$args" | grep -o '<Days>[0-9]*' | head -1 | tr -cd '0-9' >"$SCRATCH_DIR/days"
                        ;;
                    *'M=GET'*'probe-'*) printf '%s' "${STUB_GET:-403}" ;;
                    *'probe-'*) printf '%s' "${STUB_WRITE:-200}" ;;
                    *'M=PUT'*'P=/em-'*) printf '%s ' "${STUB_CREATE:-200}" ;;
                    *'M=GET'*) printf '%s' "${STUB_LIST:-403}" ;;
                    *) printf '%s ' "${STUB_CREATE:-200}" ;;
                esac
                ;;
            # The lifecycle read-back carries B= but no P=, and it runs a filter inside the
            # pod. Execute it for real so the filter is exercised, with the fake curl acting
            # as the server.
            *'B=em-'*)
                while (($#)) && [[ $1 != -- ]]; do shift; done
                shift
                exec "$@" ;;
            *) printf '%s' "${STUB_ANON:-403}" ;;
        esac
        ;;
esac
exit 0
STUB
# The fake curl emulates the server for the two calls that run a real pipeline inside the
# pod. Everything else is answered by the kubectl stub directly.
cat >"$scratch/bin/curl" <<'STUB'
#!/usr/bin/env bash
args="$*"
case "$args" in
    *'?lifecycle'*)
        if [[ $args == *'-X PUT'* ]]; then
            printf '%s' "$args" | grep -o '<Days>[0-9]*' | head -1 | tr -cd '0-9' >"$SCRATCH_DIR/days"
            printf '200'
        else
            applied=${STUB_LIFECYCLE_FORCE:-$(cat "$SCRATCH_DIR/days" 2>/dev/null)}
            printf '<LifecycleConfiguration><Rule><Expiration><Days>%s</Days></Expiration></Rule></LifecycleConfiguration>' "$applied"
        fi
        ;;
    *) printf '403' ;;
esac
STUB
chmod +x "$scratch/bin/kubectl" "$scratch/bin/curl"
export K0S_KUBECONFIG="$scratch/admin.conf"
printf 'clusters: []\n' >"$K0S_KUBECONFIG"
# The per-environment keys already exist for every case except the first, which is the
# one that creates them; the stub answers "present" for both paths.
export STUB_SECRET_PRESENT=1

run() {
    : >"$CALLS"
    bash "$repo/scripts/rustfs.sh" "$@"
}

# 1. keys creates a bucket, a key and a policy per environment, plus the supervisor.
if ! run keys >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'keys must succeed with a running pod' >&2
    exit 1
fi
grep -Fq 'created bucket em-dev' "$scratch/out"
grep -Fq 'em-dev: write-only key ' "$scratch/out"
grep -Fq 'rustfs: supervisor key ' "$scratch/out"
grep -Fq 'keys provisioned for: dev test qa prod' "$scratch/out"
cases=$((cases + 1))

# 2. one policy per environment, named for the environment, and one supervisor policy.
grep -Fq 'add-canned-policy?name=writeonly-dev' "$CALLS"
grep -Fq 'add-canned-policy?name=writeonly-prod' "$CALLS"
grep -Fq 'add-canned-policy?name=supervisor-read' "$CALLS"
cases=$((cases + 1))

# 3. the writer policy is write-only: it must not carry a read or list action.
grep -Fq 's3:PutObject' "$CALLS"
if grep -Fq 's3:GetObject' <<<"$(grep 'writeonly-dev' "$CALLS")"; then
    echo 'the writer policy must not grant s3:GetObject' >&2
    exit 1
fi
cases=$((cases + 1))

# 4. verify passes when every key writes and nothing else works.
if ! run verify >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'verify must pass when the keys are enforced' >&2
    exit 1
fi
grep -Fq 'dev: write=200 read=403 list=403 cross-bucket=403  write-only, scoped, enforced' "$scratch/out"
grep -Fq 'Enforcement verified: every environment writes and cannot read or cross over.' "$scratch/out"
cases=$((cases + 1))

# 5. a key that cannot write is a failure, not a detail.
if STUB_WRITE=403 run verify >"$scratch/out" 2>&1; then
    echo 'verify must fail when the key cannot write' >&2
    exit 1
fi
grep -Fq 'dev: write=403' "$scratch/out"
grep -Fq 'NOT enforced' "$scratch/out"
cases=$((cases + 1))

# 6. a key that can write into another environment's bucket breaks isolation, which is
# the whole reason for the bucket per environment.
if STUB_CROSS=200 run verify >"$scratch/out" 2>&1; then
    echo 'verify must fail when a key reaches another bucket' >&2
    exit 1
fi
grep -Fq 'cross-bucket=200  NOT enforced' "$scratch/out"
cases=$((cases + 1))

# 7. check folds the anonymous probe in: 403 is healthy.
if ! run check >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'check must pass with a running pod and a closed store' >&2
    exit 1
fi
grep -Fq 'S3 API: answering and refusing anonymous requests (403)' "$scratch/out"
grep -Fq 'RustFS check passed.' "$scratch/out"
cases=$((cases + 1))

# 8. an open store is a failure: 200 to an anonymous request means anyone can read.
if STUB_ANON=200 run check >"$scratch/out" 2>&1; then
    echo 'check must fail when the store answers 200 anonymously' >&2
    exit 1
fi
grep -Fq 'allowing anonymous access (200)' "$scratch/out"
cases=$((cases + 1))

# 9. no running pod is a failure with a reason, not a stack of 403s.
if STUB_RUSTFS_PHASE=Pending run verify >"$scratch/out" 2>&1; then
    echo 'verify must refuse while the pod is not Running' >&2
    exit 1
fi
grep -Fq 'RustFS is not Running; run the install action first' "$scratch/out"
cases=$((cases + 1))

# 10. an unknown action prints usage and exits 2 without touching the cluster.
if run nonsense >"$scratch/out" 2>&1; then
    echo 'an unknown action must fail' >&2
    exit 1
fi
grep -Fq 'Usage: bash scripts/rustfs.sh' "$scratch/out"
if [[ -s $CALLS ]]; then
    echo 'usage must not reach the cluster' >&2
    exit 1
fi
cases=$((cases + 1))

# 11. retention applies one window per environment and reads each one back.
if ! run retention >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'retention must apply the expiry and confirm it' >&2
    exit 1
fi
grep -Fq 'em-dev: objects expire after 3 days' "$scratch/out"
grep -Fq 'em-test: objects expire after 7 days' "$scratch/out"
grep -Fq 'em-prod: objects expire after 30 days' "$scratch/out"
cases=$((cases + 1))

# 12. a rule the server accepted but did not store must fail: the export would keep
# growing while the output claimed an expiry.
if STUB_LIFECYCLE_FORCE=99 run retention >"$scratch/out" 2>&1; then
    echo 'retention must fail when the read-back disagrees' >&2
    exit 1
fi
grep -Fq 'asked for 3 days, the server reports 99' "$scratch/out"
cases=$((cases + 1))

# 13. console explains both ways in and opens a port-forward, which is the recommended one.
if ! run console >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'console must explain how to reach it and open the tunnel' >&2
    exit 1
fi
grep -Fq 'The console is deliberately not published' "$scratch/out"
grep -Fq 'http://127.0.0.1:9001' "$scratch/out"
grep -Fq 'tailscale serve' "$scratch/out"
grep -Fq 'port-forward svc/rustfs' "$CALLS"
cases=$((cases + 1))

echo "$cases rustfs cases passed"
