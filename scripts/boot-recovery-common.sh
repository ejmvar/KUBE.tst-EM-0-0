#!/usr/bin/env bash

# Shared settings and helpers for the boot-recovery workflows.
# Source scripts/env-load.sh first; it defines $repo and loads the project env.
#
# Nothing here mutates the host at source time. Every check is read-only so the
# same helpers serve the read-only check and the unit that restore runs at boot.

BOOT_UNIT=${BOOT_UNIT:-em-lab-autostart}
BOOT_UNIT_NAME="$BOOT_UNIT.service"
# Absolute $HOME and no XDG override: a sandbox that rewrites XDG_CONFIG_HOME must
# not move the unit away from the directory systemd --user actually reads.
BOOT_UNIT_DIR=${BOOT_UNIT_DIR:-${HOME}/.config/systemd/user}
# Used by scripts/boot-recovery.sh through this source, not inside this file.
# shellcheck disable=SC2034
BOOT_UNIT_PATH="$BOOT_UNIT_DIR/$BOOT_UNIT_NAME"
BOOT_STATE_DIR=${BOOT_STATE_DIR:-${HOME}/.local/state/em-lab}
BOOT_ENV_FILE=${BOOT_ENV_FILE:-$BOOT_STATE_DIR/boot-recovery.env}
BOOT_LOG_FILE=${BOOT_LOG_FILE:-$BOOT_STATE_DIR/autostart.log}
BOOT_START_TIMEOUT=${BOOT_START_TIMEOUT:-300}

# The k0s paths are declared here instead of sourcing scripts/k0s-common.sh, so a
# host that never installed k0s still gets a usable state report and this script
# has no dependency on the k0s workflow files. The values match k0s-common.sh.
K0S_STATE_DIR=${K0S_STATE_DIR:-$repo/.k0s}
K0S_BIN=${K0S_BIN:-$K0S_STATE_DIR/bin/k0s}
K0S_KUBECONFIG=${K0S_KUBECONFIG:-$K0S_STATE_DIR/admin.conf}

# The unit starts a cluster only when the operator enabled it. k0s is opt-in
# because it is a host-level service the operator may have removed on purpose.
boot_setting() {
    local key=$1 file=${2:-$BOOT_ENV_FILE} line
    [[ -f $file ]] || return 1
    line=$(grep -E "^${key}=" "$file" | tail -n 1) || return 1
    case ${line#*=} in
        yes) return 0 ;;
        *) return 1 ;;
    esac
}

# runtime_state prints one word: rootless-podman, docker, podman-rootful or missing.
runtime_state() {
    case "$KIND_EXPERIMENTAL_PROVIDER" in
        podman)
            command -v podman >/dev/null 2>&1 || { echo missing; return 0; }
            if podman info --format '{{.Host.Security.Rootless}}' 2>/dev/null | grep -Fxq true; then
                echo rootless-podman
            else
                echo podman-rootful
            fi
            ;;
        docker)
            command -v docker >/dev/null 2>&1 || { echo missing; return 0; }
            echo docker
            ;;
        *)
            echo missing
            ;;
    esac
}

# linger_state prints enabled, disabled, unknown or unavailable.
linger_state() {
    local account out
    account=${USER:-$(id -un)}
    command -v loginctl >/dev/null 2>&1 || { echo unavailable; return 0; }
    if ! out=$(loginctl show-user "$account" -p Linger 2>/dev/null); then
        echo unknown
        return 0
    fi
    case $out in
        Linger=yes) echo enabled ;;
        Linger=no) echo disabled ;;
        *) echo unknown ;;
    esac
}

# kind_cluster_state prints present when the selected cluster exists, absent otherwise.
# It is read-only: kind get clusters never mutates the runtime.
kind_cluster_state() {
    command -v kind >/dev/null 2>&1 || { echo kind-missing; return 0; }
    if kind get clusters 2>/dev/null | grep -Fxq -- "$CLUSTER_NAME"; then
        echo present
    else
        echo absent
    fi
}

# kind_api_state prints reachable, unreachable or unknown for the selected context.
kind_api_state() {
    command -v kubectl >/dev/null 2>&1 || { echo unknown; return 0; }
    kubectl config get-contexts -o name 2>/dev/null | grep -Fxq -- "kind-$CLUSTER_NAME" || {
        echo unknown
        return 0
    }
    if kubectl --context "kind-$CLUSTER_NAME" --request-timeout=10s cluster-info >/dev/null 2>&1; then
        echo reachable
    else
        echo unreachable
    fi
}

k0s_binary() {
    if [[ -x $K0S_BIN ]]; then
        echo "$K0S_BIN"
        return 0
    fi
    command -v k0s 2>/dev/null || return 1
}

# k0s_service_state prints installed, absent, unknown, no-binary or binary-missing.
# The host-level k0s status needs an installed binary and non-interactive sudo;
# no-binary means this host never had k0s, which is not a failure.
k0s_service_state() {
    local bin
    bin=$(k0s_binary) || { echo no-binary; return 0; }
    if sudo -n "$bin" status >/dev/null 2>&1; then
        echo installed
    elif sudo -n true >/dev/null 2>&1; then
        echo absent
    else
        echo unknown
    fi
}

# k0s_api_state prints reachable, unreachable or unknown.
k0s_api_state() {
    command -v kubectl >/dev/null 2>&1 || { echo unknown; return 0; }
    [[ -f $K0S_KUBECONFIG ]] || { echo unknown; return 0; }
    if kubectl --kubeconfig "$K0S_KUBECONFIG" --request-timeout=10s cluster-info >/dev/null 2>&1; then
        echo reachable
    else
        echo unreachable
    fi
}

unit_enabled_state() {
    command -v systemctl >/dev/null 2>&1 || { echo unavailable; return 0; }
    if systemctl --user is-enabled --quiet "$BOOT_UNIT_NAME" 2>/dev/null; then
        echo enabled
    else
        echo disabled
    fi
}

# boot_verdict prints pass, skip or fail for the whole host.
# skip means one fact could not be read in this shell (no non-interactive sudo
# for the host-level k0s service); fail means something expected is not running.
# The verdict is chosen once and every hint goes to stderr, so one branch can
# never print another branch's message.
boot_verdict() {
    local runtime linger kind_cluster kind_api k0s_service k0s_api enabled want_k0s verdict=pass

    runtime=$(runtime_state)
    linger=$(linger_state)
    kind_cluster=$(kind_cluster_state)
    kind_api=$(kind_api_state)
    k0s_service=$(k0s_service_state)
    k0s_api=$(k0s_api_state)
    enabled=$(unit_enabled_state)
    want_k0s=false
    if boot_setting K0S_ENABLED; then want_k0s=true; fi

    echo "runtime: $runtime"
    echo "linger: $linger"
    echo "autostart unit: $enabled"
    echo "kind cluster ($CLUSTER_NAME): $kind_cluster"
    echo "kind API (kind-$CLUSTER_NAME): $kind_api"
    echo "k0s service: $k0s_service"
    echo "k0s API: $k0s_api"

    if [[ $runtime != rootless-podman && $runtime != docker ]]; then
        verdict=fail
        echo "hint: the $KIND_EXPERIMENTAL_PROVIDER runtime did not start for this account; check linger and the provider" >&2
    elif [[ $kind_cluster == present && $kind_api != reachable ]]; then
        verdict=fail
        echo "hint: kind nodes exist but kind-$CLUSTER_NAME does not answer; inspect the control-plane container before deleting it" >&2
    elif $want_k0s && [[ $k0s_service != installed ]]; then
        verdict=fail
        echo 'hint: k0s autostart is enabled but the host service is not installed; run k0s-cluster-up or disable k0s autostart' >&2
    elif $want_k0s && [[ $k0s_api != reachable ]]; then
        verdict=fail
        echo 'hint: k0s is installed but its API does not answer; inspect sudo k0s status' >&2
    elif [[ $enabled == enabled && $linger == disabled ]]; then
        verdict=fail
        echo 'hint: the autostart unit cannot run at boot while linger is disabled; run boot-autostart-enable' >&2
    elif [[ $k0s_service == unknown && $k0s_api != reachable ]]; then
        verdict=skip
    fi

    echo "boot verdict: $verdict"
    if [[ $verdict == fail ]]; then
        return 1
    fi
    return 0
}
