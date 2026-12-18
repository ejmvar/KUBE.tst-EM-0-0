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

# A quoted heredoc: nothing inside is interpolated by this shell, so the stub needs no
# escaped quoting. It reads its scratch directory from the environment instead.
cat >"$scratch/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
args="$*"
case "$args" in
    *'cluster-info'*) printf 'Kubernetes control plane is running\n' ;;
    *'get service nfs-server'*jsonpath*) printf '%s' "${STUB_WORLD_IP-10.101.176.79}" ;;
    *'get pv world-data-'*jsonpath*) printf '%s' "${STUB_WORLD_PV:-Bound}" ;;
    *'get pvc world-data'*jsonpath*) printf '%s' "${STUB_WORLD_PVC:-Bound}" ;;
    *'exec deployment/nfs-server'*'mkdir -p'*) exit 0 ;;
    *'exec deployment/nfs-server'*'rm -f'*) exit 0 ;;
    *'exec deployment/nfs-server'*'test -f'*)
        # Only the environment's own directory may contain the marker, unless the test
        # asks for the isolation to be broken.
        case "$args" in
            *'world/dev'*) exit 0 ;;
            *'world/qa'*) if [[ ${STUB_WORLD_LEAK:-no} == yes ]]; then exit 0; else exit 1; fi ;;
            *) exit 1 ;;
        esac
        ;;
    *'exec deployment/joke-app'*'world-data'*) exit 0 ;;
    *'apply -f'*)
        previous=no
        for word in $args; do
            if [[ $previous == yes ]]; then
                cp "$word" "$SCRATCH_DIR/applied.yaml"
                previous=no
            fi
            [[ $word == -f ]] && previous=yes
        done
        ;;
esac
exit 0
STUB
chmod +x "$scratch/bin/kubectl"
export K0S_KUBECONFIG="$scratch/admin.conf"
printf 'clusters: []\n' >"$K0S_KUBECONFIG"
export STORAGE_WAIT=4

run() {
    : >"$CALLS"
    rm -f "$scratch/applied.yaml"
    bash "$repo/scripts/k0s-world-data.sh" "$@"
}

# 1. install refuses without the NFS server, and says which action to run.
if STUB_WORLD_IP='' run install >"$scratch/out" 2>&1; then
    echo 'install must refuse without the nfs-server Service' >&2
    exit 1
fi
grep -Fq 'run k0s:storage:install-nfs first' "$scratch/out"
cases=$((cases + 1))

# 2. install fills the address in one place and leaves no placeholder behind.
if ! run install >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'install must succeed with a reachable server and unbound-free claims' >&2
    exit 1
fi
grep -Fq 'server: 10.101.176.79' "$scratch/applied.yaml"
if grep -Fq '__NFS_SERVER__' "$scratch/applied.yaml"; then
    echo 'the applied manifest still carries the placeholder' >&2
    exit 1
fi
cases=$((cases + 1))

# 3. one directory per usable environment, and none for production.
grep -Fq 'mkdir -p /exports/world/dev /exports/world/test /exports/world/qa' "$CALLS"
if grep -Fq '/exports/world/prod' "$CALLS"; then
    echo 'production must not get a world-data directory' >&2
    exit 1
fi
cases=$((cases + 1))

# 4. install waits for the claims and names the next step.
grep -Fq 'every world-data claim is Bound' "$scratch/out"
grep -Fq 'make k0s-envs-deploy' "$scratch/out"
cases=$((cases + 1))

# 5. check passes when the marker stays inside its own environment.
if ! run check >"$scratch/out" 2>&1; then
    cat "$scratch/out" >&2
    echo 'check must pass when the volumes are bound and isolated' >&2
    exit 1
fi
grep -Fq 'dev wrote ' "$scratch/out"
grep -Fq 'world-data check passed: one volume per environment, isolated by path.' "$scratch/out"
cases=$((cases + 1))

# 6. check fails when a claim is not Bound.
if STUB_WORLD_PVC=Pending run check >"$scratch/out" 2>&1; then
    echo 'check must fail on an unbound claim' >&2
    exit 1
fi
grep -Fq 'em-dev/world-data: Pending' "$scratch/out"
cases=$((cases + 1))

# 7. check fails when one environment can see another's file: that would be the whole
# point of the volume lost, and it must not pass silently.
if STUB_WORLD_LEAK=yes run check >"$scratch/out" 2>&1; then
    echo "check must fail when an environment sees another one's file" >&2
    exit 1
fi
grep -Fq "dev's marker is visible in qa; the environments are not isolated" "$scratch/out"
cases=$((cases + 1))

# 8. an unknown action prints usage and exits 2 without touching the cluster.
if run nonsense >"$scratch/out" 2>&1; then
    echo 'an unknown action must fail' >&2
    exit 1
fi
grep -Fq 'Usage: bash scripts/k0s-world-data.sh' "$scratch/out"
if [[ -s $CALLS ]]; then
    echo 'usage must not reach the cluster' >&2
    exit 1
fi
cases=$((cases + 1))

# 9. every overlay that mounts world-data still declares its replica count: a
# truncated kustomization deploys zero pods and reports success anyway.
for overlay in dev test qa; do
    if ! grep -A1 -E '^  - name: joke-app$' "$repo/k0s/overlays/$overlay/kustomization.yaml" | grep -Fq 'count: 2'; then
        echo "overlay $overlay lost its replica count" >&2
        exit 1
    fi
done
cases=$((cases + 1))

echo "$cases k0s world-data cases passed"
