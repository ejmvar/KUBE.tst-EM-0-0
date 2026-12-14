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

# kubectl answers the three shapes the proof asks for. The writer's token is captured
# from its own arguments, so the reader can return exactly what the writer wrote; that
# is what makes a "shares nothing" stub distinguishable from a "shares the volume" one.
cat >"$scratch/bin/kubectl" <<STUB
#!/usr/bin/env bash
printf 'kubectl %s\n' "\$*" >>"\$CALLS"
args="\$*"
case "\$args" in
    *'cluster-info'*) printf 'Kubernetes control plane is running\n' ;;
    *'get pods'*'jsonpath='*)
        count=\${STUB_RWX_PODS:-2}
        if((count >= 1)); then printf 'joke-app-writer\n'; fi
        if((count >= 2)); then printf 'joke-app-reader\n'; fi
        if((count >= 3)); then printf 'joke-app-third\n'; fi
        ;;
    *'exec joke-app-writer'*'rwx-proof'*'rm -f'*) exit 0 ;;
    *'exec joke-app-writer'*'rwx-proof'*)
        token=\$(grep -oE '[0-9]{8}T[0-9]{6}Z-joke-app-[a-z0-9]+' <<<"\$args" | head -1)
        printf '%s' "\$token" >"$scratch/written"
        ;;
    *'exec joke-app-reader'*'cat'*)
        case "\${STUB_RWX_READER:-echo}" in
            echo) cat "$scratch/written" 2>/dev/null || true ;;
            different) printf 'a-different-token\n' ;;
            empty) ;;
        esac
        ;;
esac
exit 0
STUB
chmod +x "$scratch/bin/kubectl"

# require_cluster insists on a kubeconfig file; the test only needs it to exist.
export K0S_KUBECONFIG="$scratch/admin.conf"
printf 'clusters: []\n' >"$K0S_KUBECONFIG"

run() {
    : >"$CALLS"
    bash "$repo/scripts/k0s-rwx-proof.sh" "$@"
}

# 1. two replicas that share the volume pass and name both pods.
if ! run dev >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'the proof must pass when both replicas share the volume' >&2
    exit 1
fi
grep -Fq 'writer pod: joke-app-writer' "$scratch/out"
grep -Fq 'reader pod: joke-app-reader' "$scratch/out"
grep -Fq 'token read by joke-app-reader: ' "$scratch/out"
grep -Fq 'RWX proof passed: a file written by joke-app-writer was read by joke-app-reader.' "$scratch/out"
grep -Fq 'removed /env-data/rwx-proof from em-dev' "$scratch/out"
cases=$((cases + 1))

# 2. the token names the writer, so a private directory cannot pass as shared.
grep -Eq 'token written by joke-app-writer: [0-9]{8}T[0-9]{6}Z-joke-app-writer' "$scratch/out"
cases=$((cases + 1))

# 3. --keep leaves the file and says so.
if ! run dev --keep >"$scratch/out" 2>&1; then
    echo 'the proof must pass with --keep' >&2
    exit 1
fi
grep -Fq 'kept /env-data/rwx-proof in em-dev' "$scratch/out"
if grep -Fq 'rm -f /env-data/rwx-proof' "$CALLS"; then
    echo '--keep must not remove the proof file' >&2
    exit 1
fi
cases=$((cases + 1))

# 4. one replica cannot prove sharing, and the message says what to do.
if STUB_RWX_PODS=1 run dev >"$scratch/out" 2>&1; then
    echo 'the proof must refuse with a single replica' >&2
    exit 1
fi
grep -Fq 'need two running replicas in em-dev to prove sharing; found 1' "$scratch/out"
grep -Fq 'make k0s-envs-deploy' "$scratch/out"
cases=$((cases + 1))

# 5. no replicas at all is the same failure, not a silent pass.
if STUB_RWX_PODS=0 run dev >"$scratch/out" 2>&1; then
    echo 'the proof must refuse with no replicas' >&2
    exit 1
fi
grep -Fq 'found 0' "$scratch/out"
cases=$((cases + 1))

# 6. a reader that sees different bytes fails, because that is two private volumes.
if STUB_RWX_READER=different run dev >"$scratch/out" 2>&1; then
    echo 'the proof must fail when the replicas see different bytes' >&2
    exit 1
fi
grep -Fq 'the two replicas see different bytes' "$scratch/out"
cases=$((cases + 1))

# 7. a reader that sees nothing fails and names the pods.
if STUB_RWX_READER=empty run dev >"$scratch/out" 2>&1; then
    echo 'the proof must fail when nothing can be read back' >&2
    exit 1
fi
grep -Fq 'joke-app-reader could not read /env-data/rwx-proof; the two replicas are not sharing it' "$scratch/out"
cases=$((cases + 1))

# 8. an unknown flag prints usage and exits 2, touching nothing.
if run --nonsense >"$scratch/out" 2>&1; then
    echo 'an unknown flag must fail' >&2
    exit 1
fi
grep -Fq 'Usage: bash scripts/k0s-rwx-proof.sh' "$scratch/out"
if [[ -s $CALLS ]]; then
    echo 'usage must not reach the cluster' >&2
    exit 1
fi
cases=$((cases + 1))

echo "$cases k0s rwx-proof cases passed"
