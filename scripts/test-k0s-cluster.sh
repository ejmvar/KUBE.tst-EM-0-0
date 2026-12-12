#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

export CALLS="$scratch/calls"
export PATH="$scratch:$PATH"
export K0S_STATE_DIR="$scratch/state"
export K0S_BIN="$K0S_STATE_DIR/bin/k0s"
export K0S_KUBECONFIG="$K0S_STATE_DIR/admin.conf"
export K0S_INSTALLED_CONFIG="$scratch/etc/k0s/k0s.yaml"
export K0S_DATA_DIR="$scratch/k0s-data"
export K0S_IMAGE_ENGINE=podman
export K0S_BOOTSTRAP_WAIT=0
export K0S_API_WAIT=${K0S_API_WAIT:-5}
export STUB_API_CALLS="$scratch/api_calls"
export K0S_MIN_MEMORY_GB=0
export K0S_MIN_DISK_GB=0
export K0S_VERSION=v0.0.1-test
export STUB_INSTALL_FLAG="$scratch/installed"
export STUB_K0S_VERSION=$K0S_VERSION
: >"$CALLS"
cases=0

arch=$(case "$(uname -m)" in
    x86_64|amd64) echo amd64 ;;
    aarch64|arm64) echo arm64 ;;
    *) echo unsupported ;;
esac)
if [[ $arch == unsupported ]]; then
    echo 'Unsupported test architecture' >&2
    exit 1
fi

release="$scratch/release"
mkdir -p "$release"
cat >"$release/k0s-$K0S_VERSION-$arch" <<'SH'
#!/usr/bin/env bash
printf 'fake-k0s %s\n' "$*" >> "$CALLS"
case "${1:-}" in
    version) printf '%s\n' "$STUB_K0S_VERSION" ;;
    config) exit 0 ;;
    sysinfo)
        printf 'Total memory: 1 GiB (pass)\n'
        if [[ ${STUB_SYSINFO_FAIL:-} == yes ]]; then
            printf 'Missing mount (fail)\n'
            exit 1
        fi
        ;;
    install) : >"$STUB_INSTALL_FLAG" ;;
    status)
        [[ -f $STUB_INSTALL_FLAG ]] || exit 1
        ;;
    stop|reset) rm -f "$STUB_INSTALL_FLAG" ;;
    ctr)
        case "${2:-}" in
            images)
                case "${3:-}" in
                    import) exit 0 ;;
                    ls) printf '%s\n' "${STUB_IMAGES:-}" ;;
                esac
                ;;
        esac
        ;;
esac
exit 0
SH
chmod +x "$release/k0s-$K0S_VERSION-$arch"
sum=$(sha256sum "$release/k0s-$K0S_VERSION-$arch" | awk '{print $1}')
export K0S_DOWNLOAD_BASE="file://$release"
export K0S_SUM_AMD64=$sum
export K0S_SUM_ARM64=$sum

cat >"$scratch/sudo" <<'SH'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$CALLS"
cmd=${1:-}
shift || true
case "$cmd" in
    -v) exit 0 ;;
    -n) [[ ${1:-} == true ]] && exit 0; exit 1 ;;
    install|test|cat|cmp) exec "$cmd" "$@" ;;
    *)
        [[ ${cmd##*/} == k0s ]] && exec "$cmd" "$@"
        exit 0
        ;;
esac
SH

cat >"$scratch/kubectl" <<'SH'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
case "$*" in
    'version --client'*) printf 'Client Version: v1.37.3\n' ;;
    *' wait --for=condition=Ready nodes --all'*)
        [[ ${STUB_NODE_NOT_READY:-} == yes ]] && exit 1
        ;;
    *' wait --for=condition=Ready pods --all'*)
        [[ ${STUB_SYSTEM_NOT_READY:-} == yes ]] && exit 1
        ;;
    *'jsonpath={.items[*].spec.taints[*].key}'*) printf '%s' "${STUB_TAINTS:-}" ;;
    *'jsonpath={.items[*].metadata.name}'*) printf 'k0s-lab' ;;
    *'jsonpath={.items[*].status.nodeInfo.kubeletVersion}'*) printf 'v1.37.3' ;;
    *'get nodes -o wide'*|*'get nodes'*)
        printf 'NAME      STATUS   ROLES           AGE   VERSION\n'
        printf 'k0s-lab   Ready    control-plane   1m    v1.37.3\n'
        ;;
    *'get pods'*)
        printf 'coredns-abc    1/1   Running   0   1m\n'
        printf 'kube-router-x  1/1   Running   0   1m\n'
        ;;
    *'cluster-info'*)
        if [[ -n ${STUB_API_FAILS:-} && -n ${STUB_API_CALLS:-} ]]; then
            n=$(cat "$STUB_API_CALLS" 2>/dev/null || echo 0)
            n=$((n + 1))
            printf '%s\n' "$n" >"$STUB_API_CALLS"
            (( n <= STUB_API_FAILS )) && exit 1
        fi
        printf 'Kubernetes control plane is running at https://localhost:6443\n'
        ;;
esac
exit 0
SH

cat >"$scratch/podman" <<'SH'
#!/usr/bin/env bash
printf 'podman %s\n' "$*" >>"$CALLS"
case "$1" in
    --version) printf 'podman version 4.9.3\n' ;;
    image) [[ ${STUB_IMAGE_PRESENT:-} == yes ]] && exit 0; exit 1 ;;
    save) : >"$5" ;;
esac
SH

cat >"$scratch/stat" <<'SH'
#!/usr/bin/env bash
if [[ $1 == -fc && $2 == %T ]]; then
    printf '%s\n' "${STUB_CGROUP:-cgroup2fs}"
    exit 0
fi
exec /usr/bin/stat "$@"
SH

cat >"$scratch/ss" <<'SH'
#!/usr/bin/env bash
exit 0
SH
chmod +x "$scratch"/sudo "$scratch"/kubectl "$scratch"/podman "$scratch"/stat "$scratch"/ss

reset_state() {
    : >"$CALLS"
    rm -f "$STUB_INSTALL_FLAG" "$K0S_KUBECONFIG" "$K0S_BIN"
    rm -rf "$K0S_INSTALLED_CONFIG"
}

fake_kubeconfig() {
    mkdir -p "$K0S_DATA_DIR/pki" "$(dirname -- "$K0S_KUBECONFIG")"
    printf 'apiVersion: v1\nkind: Config\n' >"$K0S_DATA_DIR/pki/admin.conf"
    cp "$K0S_DATA_DIR/pki/admin.conf" "$K0S_KUBECONFIG"
}

expect_failure() {
    local message=$1
    shift
    if bash "$repo/scripts/k0s-cluster.sh" "$@" >"$scratch/output" 2>&1; then
        echo "Expected '$*' to fail" >&2
        exit 1
    fi
    grep -Fq -- "$message" "$scratch/output" || {
        echo "Missing message '$message' in output of '$*'" >&2
        cat "$scratch/output" >&2
        exit 1
    }
    cases=$((cases + 1))
}

# 1. Usage errors do not call any tool.
reset_state
if bash "$repo/scripts/k0s-cluster.sh" unexpected >"$scratch/output" 2>&1; then
    echo 'Expected an unknown action to fail' >&2
    exit 1
fi
grep -Fq 'Usage: bash scripts/k0s-cluster.sh' "$scratch/output"
test ! -s "$CALLS"
cases=$((cases + 1))

# 2. Both explanations state the objective and the signals.
for name in k0s-cluster k0s-envs; do
    output=$(bash "$repo/scripts/$name-explanation.sh")
    for needle in 'Objective:' 'Success:' 'Failure:'; do
        grep -Fq -- "$needle" <<<"$output"
    done
done
cases=$((cases + 1))

# 3. State on a clean host reports missing tools and no cluster.
reset_state
bash "$repo/scripts/k0s-cluster.sh" state >"$scratch/output"
grep -Fq 'k0s binary: absent' "$scratch/output"
grep -Fq 'cluster API: unreachable' "$scratch/output"
if grep -Fq ' stop ' "$CALLS"; then
    echo 'down must not stop an installation that is already absent' >&2
    exit 1
fi
cases=$((cases + 1))

# 4. Preflight passes with the stubbed prerequisites.
reset_state
bash "$repo/scripts/k0s-cluster.sh" preflight >"$scratch/output"
grep -Fq 'preflight passed' "$scratch/output"
grep -Fq 'ports: 6443 and 9443 are free' "$scratch/output"
cases=$((cases + 1))

# 5. Preflight rejects a cgroup v1 host before creating anything.
env STUB_CGROUP=cgroupfs bash "$repo/scripts/k0s-cluster.sh" preflight >"$scratch/output" 2>&1 && {
    echo 'Expected a cgroup v1 host to fail preflight' >&2
    exit 1
}
grep -Fq 'cgroup v2 is required' "$scratch/output"
cases=$((cases + 1))

# 6. Preflight rejects insufficient memory and a missing image engine.
env K0S_MIN_MEMORY_GB=999999 bash "$repo/scripts/k0s-cluster.sh" preflight >"$scratch/output" 2>&1 && {
    echo 'Expected low memory to fail preflight' >&2
    exit 1
}
grep -Fq 'GiB RAM is required' "$scratch/output"
env K0S_IMAGE_ENGINE=missing-engine bash "$repo/scripts/k0s-cluster.sh" preflight >"$scratch/output" 2>&1 && {
    echo 'Expected a missing image engine to fail preflight' >&2
    exit 1
}
grep -Fq "image engine 'missing-engine' not found" "$scratch/output"
cases=$((cases + 1))

# 7. Install-tools downloads, verifies, and validates the pinned binary.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >"$scratch/output"
grep -Fq "Installed $K0S_BIN ($K0S_VERSION) after a verified checksum" "$scratch/output"
grep -Fq "Config valid: $repo/k0s/k0s.yaml" "$scratch/output"
test -x "$K0S_BIN"
grep -Fq "fake-k0s config validate --config $repo/k0s/k0s.yaml" "$CALLS"
cases=$((cases + 1))

# 8. Install-tools is idempotent and reports the existing binary.
bash "$repo/scripts/k0s-cluster.sh" install-tools >"$scratch/output"
grep -Fq "k0s $K0S_VERSION already present" "$scratch/output"
cases=$((cases + 1))

# 9. A checksum mismatch refuses the binary.
reset_state
env K0S_SUM_AMD64=deadbeef K0S_SUM_ARM64=deadbeef \
    bash "$repo/scripts/k0s-cluster.sh" install-tools >"$scratch/output" 2>&1 && {
    echo 'Expected a bad checksum to fail' >&2
    exit 1
}
grep -Fq 'Checksum mismatch' "$scratch/output"
grep -Fq 'Refusing to install an unverified binary' "$scratch/output"
test ! -e "$K0S_BIN"
cases=$((cases + 1))

# 10. Preflight reports k0s sysinfo failures once the binary exists.
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
env STUB_SYSINFO_FAIL=yes bash "$repo/scripts/k0s-cluster.sh" preflight >"$scratch/output" 2>&1 && {
    echo 'Expected a failing sysinfo to fail preflight' >&2
    exit 1
}
grep -Fq 'k0s sysinfo reported failing checks' "$scratch/output"
cases=$((cases + 1))

# 11. Up refuses a host that already runs k0s.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
: >"$STUB_INSTALL_FLAG"
expect_failure 'k0s is already installed on this host' up
if grep -Fq ' install controller ' "$CALLS"; then
    echo 'up must not reinstall when an installation already exists' >&2
    exit 1
fi

# 12. Up installs the service, copies the kubeconfig, and waits for a clean node.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
: >"$CALLS"
fake_kubeconfig
bash "$repo/scripts/k0s-cluster.sh" up >"$scratch/output"
grep -Fq 'k0s cluster is up: k0s-lab' "$scratch/output"
grep -Fq "sudo install -D -m 0644 $repo/k0s/k0s.yaml $K0S_INSTALLED_CONFIG" "$CALLS"
grep -Fq "sudo $K0S_BIN install controller --enable-worker --no-taints --config $K0S_INSTALLED_CONFIG --start" "$CALLS"
grep -Fq "kubectl --kubeconfig $K0S_KUBECONFIG cluster-info" "$CALLS"
grep -Fq "kubectl --kubeconfig $K0S_KUBECONFIG wait --for=condition=Ready nodes --all --timeout=180s" "$CALLS"
test -f "$K0S_KUBECONFIG"
test "$(stat -c %a "$K0S_KUBECONFIG")" = 600
cases=$((cases + 1))

# 13. Up fails when the node stays tainted.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
fake_kubeconfig
env STUB_TAINTS=node-role.kubernetes.io/master \
    bash "$repo/scripts/k0s-cluster.sh" up >"$scratch/output" 2>&1 && {
    echo 'Expected a tainted node to fail up' >&2
    exit 1
}
grep -Fq 'carries taints (node-role.kubernetes.io/master)' "$scratch/output"
cases=$((cases + 1))

# 14. Check passes on a healthy cluster and fails on config drift.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
fake_kubeconfig
bash "$repo/scripts/k0s-cluster.sh" up >/dev/null
: >"$CALLS"
bash "$repo/scripts/k0s-cluster.sh" check >"$scratch/output"
grep -Fq 'k0s cluster check passed' "$scratch/output"
grep -Fq "sudo $K0S_BIN status" "$CALLS"
grep -Fq "sudo cmp -s $repo/k0s/k0s.yaml $K0S_INSTALLED_CONFIG" "$CALLS"
printf 'drift\n' >>"$K0S_INSTALLED_CONFIG"
bash "$repo/scripts/k0s-cluster.sh" check >"$scratch/output" 2>&1 && {
    echo 'Expected config drift to fail check' >&2
    exit 1
}
grep -Fq 'differs from' "$scratch/output"
cases=$((cases + 1))

# 15. Down reports nothing to remove on a clean host.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
bash "$repo/scripts/k0s-cluster.sh" down >"$scratch/output"
grep -Fq 'No k0s installation found; nothing to remove' "$scratch/output"
if grep -Fq ' reset' "$CALLS"; then
    echo 'down must not reset when no installation exists' >&2
    exit 1
fi
cases=$((cases + 1))

# 16. Down stops, resets, removes the kubeconfig, and confirms the removal.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
fake_kubeconfig
bash "$repo/scripts/k0s-cluster.sh" up >/dev/null
: >"$CALLS"
bash "$repo/scripts/k0s-cluster.sh" down >"$scratch/output"
grep -Fq 'k0s reset complete' "$scratch/output"
grep -Fq "sudo $K0S_BIN stop" "$CALLS"
grep -Fq "sudo $K0S_BIN reset" "$CALLS"
test ! -e "$K0S_KUBECONFIG"
cases=$((cases + 1))

# 17. Smoke refuses an existing installation and passes on a clean host.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
: >"$STUB_INSTALL_FLAG"
expect_failure 'Refusing to run the smoke test' smoke
rm -f "$STUB_INSTALL_FLAG"
fake_kubeconfig
: >"$CALLS"
bash "$repo/scripts/k0s-cluster.sh" smoke >"$scratch/output"
grep -Fq 'k0s cluster smoke test passed' "$scratch/output"
grep -Fq "sudo $K0S_BIN reset" "$CALLS"
test ! -e "$STUB_INSTALL_FLAG"
cases=$((cases + 1))

# 18. Verify refuses an existing installation and an answering cluster.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
: >"$STUB_INSTALL_FLAG"
expect_failure 'Refusing to verify from zero' verify
rm -f "$STUB_INSTALL_FLAG"
fake_kubeconfig
expect_failure 'Refusing to verify from zero' verify
cases=$((cases + 1))

# 19. Verify runs the whole path on a clean host and ends with no cluster.
reset_state
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
: >"$CALLS"
STUB_IMAGES=localhost/joke-app:0.1.1 K0S_ENVIRONMENTS='' \
    bash "$repo/scripts/k0s-cluster.sh" verify >"$scratch/output"
grep -Fq 'From-zero verification passed' "$scratch/output"
grep -Fq "sudo $K0S_BIN install controller --enable-worker --no-taints" "$CALLS"
grep -Fq "sudo $K0S_BIN ctr images import" "$CALLS"
grep -Fq "sudo $K0S_BIN stop" "$CALLS"
grep -Fq "sudo $K0S_BIN reset" "$CALLS"
test ! -e "$K0S_KUBECONFIG"
cases=$((cases + 1))

# 23. up survives a control plane that is not listening yet: the kubeconfig
#     exists before the API binds, which used to fail the whole run.
reset_state
: >"$STUB_API_CALLS"
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
STUB_API_FAILS=2 bash "$repo/scripts/k0s-cluster.sh" up >"$scratch/output" 2>&1
grep -Fq 'k0s cluster is up' "$scratch/output"
test "$(cat "$STUB_API_CALLS")" -ge 3
cases=$((cases + 1))

# 24. up fails with the journal hint when the API never answers.
reset_state
: >"$STUB_API_CALLS"
bash "$repo/scripts/k0s-cluster.sh" install-tools >/dev/null
STUB_API_FAILS=999 K0S_API_WAIT=1 bash "$repo/scripts/k0s-cluster.sh" up >"$scratch/output" 2>&1 && {
    echo 'up must fail when the API never answers' >&2
    exit 1
}
grep -Fq 'did not answer within' "$scratch/output"
grep -Fq 'journalctl -u k0scontroller' "$scratch/output"
cases=$((cases + 1))

echo "$cases k0s cluster cases passed"