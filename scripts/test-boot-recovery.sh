#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

export CALLS="$scratch/calls"
export PATH="$scratch/bin:$PATH"
export BOOT_UNIT_DIR="$scratch/unit"
export BOOT_STATE_DIR="$scratch/state"
export BOOT_UNIT=em-lab-test
export BOOT_UNIT_NAME=em-lab-test.service
export BOOT_UNIT_PATH="$BOOT_UNIT_DIR/em-lab-test.service"
export BOOT_ENV_FILE="$BOOT_STATE_DIR/boot-recovery.env"
export BOOT_LOG_FILE="$BOOT_STATE_DIR/autostart.log"
export K0S_BIN="$scratch/state/bin/k0s"
export K0S_KUBECONFIG="$scratch/state/admin.conf"
export KIND_EXPERIMENTAL_PROVIDER=podman
export CLUSTER_NAME=em-tst-00
mkdir -p "$scratch/bin" "$BOOT_STATE_DIR"
: >"$CALLS"
cases=0

# Every stub appends to $CALLS so a test can prove what ran and in what order.

cat >"$scratch/bin/podman" <<'SH'
#!/usr/bin/env bash
printf 'podman %s\n' "$*" >>"$CALLS"
case "${STUB_PODMAN:-rootless}" in
    rootless) [[ $1 == info ]] && echo true ;;
    rootful) [[ $1 == info ]] && echo false ;;
    broken) exit 125 ;;
    missing) exit 127 ;;
esac
exit 0
SH

cat >"$scratch/bin/kind" <<'SH'
#!/usr/bin/env bash
printf 'kind %s\n' "$*" >>"$CALLS"
if [[ ${1:-} == get && ${2:-} == clusters ]]; then
    [[ ${STUB_KIND_CLUSTER:-absent} == present ]] && printf '%s\n' "$CLUSTER_NAME"
fi
exit 0
SH

cat >"$scratch/bin/kubectl" <<'SH'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
case "$*" in
    'config get-contexts -o name') printf 'kind-%s\n' "$CLUSTER_NAME" ;;
    *cluster-info*)
        [[ ${STUB_API:-reachable} == reachable ]] || exit 1
        printf 'Kubernetes control plane is running\n'
        ;;
esac
exit 0
SH

cat >"$scratch/bin/loginctl" <<'SH'
#!/usr/bin/env bash
printf 'loginctl %s\n' "$*" >>"$CALLS"
case "$*" in
    *show-user*)
        if [[ -f $STUB_LINGER_FLAG ]] || [[ ${STUB_LINGER:-no} == yes ]]; then echo 'Linger=yes'; else echo 'Linger=no'; fi
        ;;
    *enable-linger*)
        if [[ ${STUB_LINGER_REFUSES:-} == yes ]]; then exit 1; fi
        : >"$STUB_LINGER_FLAG"
        ;;
esac
exit 0
SH

cat >"$scratch/bin/systemctl" <<'SH'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$CALLS"
case "$*" in
    *is-enabled*) [[ -f $STUB_ENABLED_FLAG ]] && exit 0; exit 1 ;;
    *enable*) : >"$STUB_ENABLED_FLAG" ;;
    *disable*) rm -f "$STUB_ENABLED_FLAG" ;;
esac
exit 0
SH

cat >"$scratch/bin/sudo" <<'SH'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$CALLS"
cmd=${1:-}
shift || true
case "$cmd" in
    -n)
        [[ ${1:-} == true ]] && { [[ ${STUB_SUDO:-yes} == yes ]] && exit 0; exit 1; }
        exec "$@"
        ;;
    *) exit 0 ;;
esac
SH

mkdir -p "$(dirname -- "$K0S_BIN")"
cat >"$K0S_BIN.tmp" <<'SH'
#!/usr/bin/env bash
printf 'k0s %s\n' "$*" >>"$CALLS"
case "${1:-}" in
    status) [[ ${STUB_K0S_INSTALLED:-} == yes ]] && exit 0; exit 1 ;;
esac
exit 0
SH
chmod +x "$scratch/bin/"* "$K0S_BIN.tmp"
mv "$K0S_BIN.tmp" "$K0S_BIN"

reset_stubs() {
    : >"$CALLS"
    rm -f "$STUB_LINGER_FLAG" "$STUB_ENABLED_FLAG" "$BOOT_ENV_FILE" "$BOOT_UNIT_PATH"
    export STUB_KIND_CLUSTER=absent STUB_API=reachable STUB_LINGER=no STUB_SUDO=yes STUB_PODMAN=rootless
}

export STUB_LINGER_FLAG="$scratch/linger"
export STUB_ENABLED_FLAG="$scratch/enabled"
reset_stubs

run() {
    bash "$repo/scripts/boot-recovery.sh" "$@"
}

# 1. state names the runtime, linger, and both clusters.
run state >"$scratch/output"
grep -Fq 'runtime: rootless-podman' "$scratch/output"
grep -Fq 'linger: disabled' "$scratch/output"
grep -Fq "kind cluster ($CLUSTER_NAME): absent" "$scratch/output"
grep -Fq "kind API (kind-$CLUSTER_NAME): reachable" "$scratch/output"
cases=$((cases + 1))

# 2. check passes when nothing is expected.
run check >"$scratch/output"
grep -Fxq 'boot verdict: pass' "$scratch/output"
cases=$((cases + 1))

# 3. check fails when the kind cluster exists and its API does not answer.
STUB_KIND_CLUSTER=present STUB_API=unreachable
if run check >"$scratch/output" 2>&1; then
    echo 'An existing kind cluster with an unreachable API must fail the check' >&2
    exit 1
fi
grep -Fq "kind API (kind-$CLUSTER_NAME): unreachable" "$scratch/output"
grep -Fq 'boot verdict: fail' "$scratch/output"
cases=$((cases + 1))

# 4. check passes when the kind cluster exists and its API answers.
STUB_KIND_CLUSTER=present STUB_API=reachable
run check >"$scratch/output"
grep -Fxq 'boot verdict: pass' "$scratch/output"
reset_stubs
cases=$((cases + 1))

# 5. A disappearing runtime fails the check.
STUB_PODMAN=rootful
if run check >"$scratch/output" 2>&1; then
    echo 'A rootful Podman must not pass the rootless check' >&2
    exit 1
fi
grep -Fq 'runtime: podman-rootful' "$scratch/output"
reset_stubs

# 6. An unsupported provider fails the check instead of guessing.
if KIND_EXPERIMENTAL_PROVIDER=nonesuch run check >"$scratch/output" 2>&1; then
    echo 'An unsupported provider must fail the check' >&2
    exit 1
fi
grep -Fq 'runtime: missing' "$scratch/output"
reset_stubs

# 7. A host that never installed k0s reports no-binary and never calls sudo;
#    this account's sandbox also ships a k0s that must not be picked up here.
K0S_BIN="$scratch/absent/k0s" run state >"$scratch/output"
grep -Fq 'k0s service: no-binary' "$scratch/output"
cases=$((cases + 1))

# 8. A path name containing k0s is not mistaken for the binary.
mkdir -p "$scratch/k0s-dir"
printf '#!/usr/bin/env bash\nexit 1\n' >"$scratch/k0s-dir/notk0s"
chmod +x "$scratch/k0s-dir/notk0s"
K0S_BIN="$scratch/k0s-dir/notk0s" run state >"$scratch/output"
grep -Fq 'k0s service: absent' "$scratch/output"
cases=$((cases + 1))

# 9. check skips, never fails, when the only unreadable fact is a host that has
#    a k0s binary this shell cannot query without non-interactive sudo.
#    no-binary is a settled fact and needs no sudo, so it is not a skip.
mkdir -p "$scratch/present"
printf '#!/usr/bin/env bash\nexit 1\n' >"$scratch/present/k0s"
chmod +x "$scratch/present/k0s"
K0S_BIN="$scratch/present/k0s" STUB_SUDO=no run check >"$scratch/output"
grep -Fq 'k0s service: unknown' "$scratch/output"
grep -Fq 'boot verdict: skip' "$scratch/output"
if grep -Fxq 'boot verdict: pass' "$scratch/output"; then
    echo 'check must not report a pass when the k0s read was unproven' >&2
    exit 1
fi
reset_stubs
cases=$((cases + 1))

# 10. Enabling the unit writes kind only, enables linger, and starts the unit.
run enable >"$scratch/output"
grep -Fxq 'KIND_ENABLED=yes' "$BOOT_ENV_FILE"
grep -Fxq 'K0S_ENABLED=no' "$BOOT_ENV_FILE"
test -f "$BOOT_UNIT_PATH"
grep -Fq 'WantedBy=default.target' "$BOOT_UNIT_PATH"
grep -Fq 'Type=oneshot' "$BOOT_UNIT_PATH"
grep -Fq "Environment=CLUSTER_NAME=$CLUSTER_NAME" "$BOOT_UNIT_PATH"
grep -Fq "Environment=KIND_EXPERIMENTAL_PROVIDER=podman" "$BOOT_UNIT_PATH"
grep -Fq "ExecStart=/usr/bin/env bash $repo/scripts/boot-recovery.sh run-unit" "$BOOT_UNIT_PATH"
grep -Fq 'StandardOutput=append:' "$BOOT_UNIT_PATH"
grep -Fq 'loginctl enable-linger' "$CALLS"
grep -Fq "systemctl --user enable --now $BOOT_UNIT_NAME" "$CALLS"
grep -Fq 'Autostart enabled' "$scratch/output"
test -f "$STUB_LINGER_FLAG"
cases=$((cases + 1))

# 11. The unit PATH is absolute, so the boot session does not depend on the cwd.
grep -Eq '^Environment=PATH=/:|^Environment=PATH=/[^:]*' "$BOOT_UNIT_PATH"
if grep -Eq '^Environment=PATH=\.' "$BOOT_UNIT_PATH"; then
    echo 'The unit must not carry a relative PATH entry' >&2
    exit 1
fi
cases=$((cases + 1))

# 12. Existing settings survive an enable that does not mention them.
reset_stubs
printf 'KIND_ENABLED=yes\nK0S_ENABLED=yes\n' >"$BOOT_ENV_FILE"
run enable >"$scratch/output"
grep -Fxq 'K0S_ENABLED=yes' "$BOOT_ENV_FILE"
grep -Fq 'Enabled clusters: kind=yes k0s=yes' "$scratch/output"
cases=$((cases + 1))

# 13. An explicit K0S_ENABLED=yes enables the k0s cluster.
reset_stubs
K0S_ENABLED=yes run enable >"$scratch/output"
grep -Fxq 'K0S_ENABLED=yes' "$BOOT_ENV_FILE"
cases=$((cases + 1))

# 14. Enable refuses Docker instead of writing a unit that cannot work.
reset_stubs
if KIND_EXPERIMENTAL_PROVIDER=docker run enable >"$scratch/output" 2>&1; then
    echo 'Enable must refuse the Docker provider' >&2
    exit 1
fi
grep -Fq 'rootless Podman' "$scratch/output"
test ! -f "$BOOT_UNIT_PATH"
test ! -s "$CALLS"
cases=$((cases + 1))

# 15. Enable fails when linger cannot be enabled, and does not enable the unit.
reset_stubs
if STUB_LINGER_REFUSES=yes run enable >"$scratch/output" 2>&1; then
    echo 'Enable must fail when linger cannot be enabled' >&2
    exit 1
fi
grep -Fq 'linger must be enabled by the host administrator' "$scratch/output"
if grep -Fq 'systemctl --user enable' "$CALLS"; then
    echo 'Enable must not enable the unit before linger works' >&2
    exit 1
fi
cases=$((cases + 1))

# 16. Disable removes the unit and neither deletes a cluster nor turns linger off.
reset_stubs
run enable >/dev/null
: >"$CALLS"
run disable >"$scratch/output"
test ! -f "$BOOT_UNIT_PATH"
grep -Fq 'Autostart disabled' "$scratch/output"
grep -Fq "systemctl --user disable --now $BOOT_UNIT_NAME" "$CALLS"
if grep -Fq 'kind delete' "$CALLS" || grep -Fq 'disable-linger' "$CALLS"; then
    echo 'Disable must not delete clusters or change linger' >&2
    exit 1
fi
test -f "$STUB_LINGER_FLAG"
cases=$((cases + 1))

# 17. Disable is a no-op with a clear message when no unit exists.
run disable >"$scratch/output"
grep -Fq 'nothing to disable' "$scratch/output"
cases=$((cases + 1))

# 18. run-unit starts kind when it is enabled and leaves k0s alone.
reset_stubs
mkdir -p "$BOOT_STATE_DIR"
printf 'KIND_ENABLED=yes\nK0S_ENABLED=no\n' >"$BOOT_ENV_FILE"
run run-unit >"$scratch/output"
grep -Fq "kind create cluster --name $CLUSTER_NAME" "$CALLS"
grep -Fq '=== boot recovery finished' "$scratch/output"
grep -Fq 'k0s: not enabled for autostart' "$scratch/output"
if grep -Fq 'k0s' "$CALLS"; then
    echo 'run-unit must not touch k0s when it is not enabled' >&2
    exit 1
fi
cases=$((cases + 1))

# 19. run-unit starts neither cluster when both are disabled, even though the
#     cluster is reachable; a deliberate removal is not undone at boot.
reset_stubs
printf 'KIND_ENABLED=no\nK0S_ENABLED=no\n' >"$BOOT_ENV_FILE"
STUB_KIND_CLUSTER=present run run-unit >"$scratch/output"
grep -Fq 'kind: not enabled for autostart' "$scratch/output"
grep -Fq 'k0s: not enabled for autostart' "$scratch/output"
test ! -s "$CALLS"
cases=$((cases + 1))

# 20. run-unit fails when k0s is enabled but its service is not installed.
reset_stubs
rm -f "$BOOT_ENV_FILE"
printf 'KIND_ENABLED=no\nK0S_ENABLED=yes\n' >"$BOOT_ENV_FILE"
if run run-unit >"$scratch/output" 2>&1; then
    echo 'run-unit must fail when the enabled k0s service is missing' >&2
    exit 1
fi
grep -Fq 'its service is not installed' "$scratch/output"
grep -Fq '=== boot recovery failed' "$scratch/output"
cases=$((cases + 1))

# 21. run-unit starts an installed k0s service through sudo without a password.
reset_stubs
rm -f "$BOOT_ENV_FILE"
printf 'KIND_ENABLED=no\nK0S_ENABLED=yes\n' >"$BOOT_ENV_FILE"
STUB_K0S_INSTALLED=yes run run-unit >"$scratch/output"
grep -Eq "sudo -n .*k0s start" "$CALLS"
grep -Fq '=== boot recovery finished' "$scratch/output"
cases=$((cases + 1))

# 22. An unknown action prints the usage and exits 2 without changing anything.
reset_stubs
if run invalid >"$scratch/output" 2>&1; then
    echo 'An unknown action must fail' >&2
    exit 1
fi
grep -Fq 'Usage: bash scripts/boot-recovery.sh' "$scratch/output"
test ! -s "$CALLS"
test ! -f "$BOOT_UNIT_PATH"
cases=$((cases + 1))

# 23. The explanation is read-only and names every runner.
bash "$repo/scripts/boot-recovery-explanation.sh" >"$scratch/output"
grep -Fq 'mise run boot:state' "$scratch/output"
grep -Fq 'make boot-check' "$scratch/output"
grep -Fq 'just boot-check' "$scratch/output"
test ! -s "$CALLS"
cases=$((cases + 1))

echo "$cases boot recovery cases passed"
