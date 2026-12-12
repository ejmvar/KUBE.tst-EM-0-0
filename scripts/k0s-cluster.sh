#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/k0s-cluster.sh {state|preflight|install-tools|up|check|down|smoke|verify}

  state          Report the host, the k0s binary, the service, and the cluster read-only.
  preflight      Check host, tools, sudo, cgroup, memory, disk, ports, and the image engine.
  install-tools  Download the pinned k0s binary, verify its checksum, and validate the config.
  up             Install and start the single-node cluster, then wait for a Ready node.
  check          Verify the running cluster without changing it.
  down           Stop k0s, reset it, and remove the local kubeconfig.
  smoke          Prove create-check-delete on a host that has no k0s installation.
  verify         Prove the whole path from zero: cluster, four environments, two pods each, teardown.
TEXT
}

fail() {
    echo "preflight failed: $*" >&2
    return 1
}

cmd_state() {
    echo "host: $(hostname)"
    if [[ -x $K0S_BIN ]]; then
        echo "k0s binary: $K0S_BIN ($("$K0S_BIN" version 2>/dev/null || echo unreadable))"
        echo "k0s config: $K0S_CONFIG"
    else
        echo "k0s binary: absent at $K0S_BIN (run k0s:cluster:install-tools)"
    fi
    if [[ ! -x $K0S_BIN ]] || ! sudo -n true 2>/dev/null; then
        echo "k0s service: unknown (needs an installed binary and non-interactive sudo)"
    elif sudo -n "$K0S_BIN" status >/dev/null 2>&1; then
        echo "k0s service: installed"
    else
        echo "k0s service: not installed"
    fi
    if [[ ! -f $K0S_KUBECONFIG ]]; then
        echo "kubeconfig: missing at $K0S_KUBECONFIG"
        echo "cluster API: unreachable"
        return 0
    fi
    echo "kubeconfig: $K0S_KUBECONFIG present"
    if ! kube cluster-info >/dev/null 2>&1; then
        echo "cluster API: unreachable"
        return 0
    fi
    echo "cluster API: reachable"
    kube get nodes -o wide 2>/dev/null | sed 's/^/  /'
    local env ns running
    for env in $K0S_ENVIRONMENTS; do
        ns=$K0S_NAMESPACE_PREFIX$env
        if ! kube get namespace "$ns" >/dev/null 2>&1; then
            echo "  namespace $ns: absent"
            continue
        fi
        running=$(kube -n "$ns" get pods -l app=joke-app --no-headers 2>/dev/null |
            awk '$3 == "Running" {count++} END {print count+0}')
        echo "  namespace $ns: present, $running Running joke-app pods"
    done
}

cmd_preflight() {
    local missing=() arch image_engine mem_kb disk_kb port sysinfo

    mkdir -p "$K0S_STATE_DIR"
    echo "host: $(hostname)"
    grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release || true
    echo "kernel: $(uname -r)"
    arch=$(k0s_arch "$(uname -m)") || fail "unsupported architecture $(uname -m); k0s assets exist for x86_64 and aarch64"
    echo "architecture: $(uname -m) (k0s asset $arch)"

    for tool in curl tar sha256sum kubectl sudo; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    if ((${#missing[@]})); then
        fail "missing commands: ${missing[*]}; kubectl comes from 'mise install'"
    fi
    kubectl version --client

    [[ -d /run/systemd/system ]] || fail "systemd is not running; k0s install needs systemd or OpenRC"
    [[ $(stat -fc %T /sys/fs/cgroup) == cgroup2fs ]] || fail "cgroup v2 is required; found $(stat -fc %T /sys/fs/cgroup)"

    sudo -v || fail "sudo is required to install the k0s service and import images"
    sudo -n true || fail "sudo did not stay authenticated; run preflight again in an interactive terminal"

    mem_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
    if ((mem_kb < K0S_MIN_MEMORY_GB * 1024 * 1024)); then
        fail "at least ${K0S_MIN_MEMORY_GB} GiB RAM is required; found $((mem_kb / 1024 / 1024)) GiB"
    fi
    echo "memory: $((mem_kb / 1024 / 1024)) GiB"

    disk_kb=$(df -Pk /var/lib | awk 'NR == 2 {print $4}')
    if ((disk_kb < K0S_MIN_DISK_GB * 1024 * 1024)); then
        fail "at least ${K0S_MIN_DISK_GB} GiB free on /var/lib is required; found $((disk_kb / 1024 / 1024)) GiB"
    fi
    echo "disk: $((disk_kb / 1024 / 1024)) GiB free on /var/lib"

    if command -v ss >/dev/null 2>&1; then
        for port in "$K0S_API_PORT" "$K0S_API_ALT_PORT"; do
            if ss -Htln | awk '{print $4}' | grep -Eq ":$port\$"; then
                fail "port $port is already in use; stop the other service or change K0S_API_PORT"
            fi
        done
        echo "ports: $K0S_API_PORT and $K0S_API_ALT_PORT are free"
    else
        echo "ports: skipped, ss is not available"
    fi

    image_engine=$K0S_IMAGE_ENGINE
    command -v "$image_engine" >/dev/null 2>&1 || fail "image engine '$image_engine' not found; install podman or set K0S_IMAGE_ENGINE=docker"
    "$image_engine" --version | sed 's/^/image engine: /'

    [[ -f $K0S_CONFIG ]] || fail "k0s config $K0S_CONFIG is missing"

    if [[ -x $K0S_BIN ]]; then
        "$K0S_BIN" config validate --config "$K0S_CONFIG"
        echo "config: $K0S_CONFIG is valid for $("$K0S_BIN" version)"
        sysinfo="$K0S_STATE_DIR/sysinfo.txt"
        if ! "$K0S_BIN" sysinfo >"$sysinfo" 2>&1; then
            grep -F '(fail)' "$sysinfo" >&2 || cat "$sysinfo" >&2
            fail "k0s sysinfo reported failing checks (full output: $sysinfo)"
        fi
        echo "sysinfo: $(grep -cF '(pass)' "$sysinfo") passing checks, $(grep -cF '(warning)' "$sysinfo") warnings"
    else
        echo "sysinfo: pending, run k0s:cluster:install-tools to get the k0s host verdict"
    fi

    echo "preflight passed: this host can host the single-node k0s lab."
}

cmd_install_tools() {
    local arch sum url tmp actual sysinfo

    arch=$(k0s_arch "$(uname -m)") || {
        echo "Unsupported architecture: $(uname -m)" >&2
        return 1
    }

    if [[ -x $K0S_BIN && $("$K0S_BIN" version 2>/dev/null) == "$K0S_VERSION" ]]; then
        echo "k0s $K0S_VERSION already present at $K0S_BIN (remove it to force a new download)"
    else
        sum=$(k0s_sum "$arch") || {
            echo "No pinned checksum for architecture $arch" >&2
            return 1
        }
        url=${K0S_ASSET_URL:-$K0S_DOWNLOAD_BASE/k0s-$K0S_VERSION-$arch}
        mkdir -p "$(dirname -- "$K0S_BIN")"
        tmp=$(mktemp "$(dirname -- "$K0S_BIN")/.k0s.XXXXXXXX")
        echo "Downloading $url"
        if ! curl -fL --retry 3 --connect-timeout 15 -o "$tmp" "$url"; then
            rm -f -- "$tmp"
            echo "Download failed; check network access to the k0s release assets." >&2
            return 1
        fi
        actual=$(sha256sum "$tmp" | awk '{print $1}')
        if [[ $actual != "$sum" ]]; then
            rm -f -- "$tmp"
            echo "Checksum mismatch for k0s $K0S_VERSION ($arch)" >&2
            echo "expected: $sum" >&2
            echo "actual:   $actual" >&2
            echo "Refusing to install an unverified binary." >&2
            return 1
        fi
        chmod +x -- "$tmp"
        mv -- "$tmp" "$K0S_BIN"
        echo "Installed $K0S_BIN ($("$K0S_BIN" version)) after a verified checksum."
    fi

    "$K0S_BIN" config validate --config "$K0S_CONFIG"
    echo "Config valid: $K0S_CONFIG"
    sysinfo=$("$K0S_BIN" sysinfo 2>&1) || true
    printf '%s\n' "$sysinfo" | grep -F '(warning)' | sed 's/^/warning: /' || true
    echo "Kubernetes client: $(kubectl version --client 2>/dev/null | tr '\n' ' ')"
}

cmd_up() {
    [[ -x $K0S_BIN ]] || {
        echo "k0s binary missing at $K0S_BIN; run k0s:cluster:install-tools first." >&2
        return 1
    }
    "$K0S_BIN" config validate --config "$K0S_CONFIG"

    if k0s_installed; then
        echo "k0s is already installed on this host." >&2
        echo "Run k0s:cluster:check to verify it, or k0s:cluster:down to remove it." >&2
        return 1
    fi

    mkdir -p "$K0S_STATE_DIR"
    sudo install -D -m 0644 "$K0S_CONFIG" "$K0S_INSTALLED_CONFIG"
    echo "Installed config: $K0S_INSTALLED_CONFIG"
    sudo "$K0S_BIN" install controller --enable-worker --no-taints \
        --config "$K0S_INSTALLED_CONFIG" --start

    local waited=0
    while ((waited < K0S_BOOTSTRAP_WAIT)); do
        if sudo test -f "$K0S_DATA_DIR/pki/admin.conf"; then
            break
        fi
        sleep 1
        waited=$((waited + 1))
    done
    if ! sudo test -f "$K0S_DATA_DIR/pki/admin.conf"; then
        echo "k0s did not write $K0S_DATA_DIR/pki/admin.conf within ${K0S_BOOTSTRAP_WAIT}s." >&2
        echo "Inspect: sudo journalctl -u k0scontroller" >&2
        return 1
    fi

    # The redirect runs as this user on purpose: read the root-owned file with
    # sudo, write the copy as the account that will use it.
    # shellcheck disable=SC2024
    sudo cat "$K0S_DATA_DIR/pki/admin.conf" >"$K0S_KUBECONFIG"
    chmod 600 "$K0S_KUBECONFIG"
    echo "Kubeconfig: $K0S_KUBECONFIG"

    wait_api
    kube cluster-info
    kube wait --for=condition=Ready nodes --all --timeout="$K0S_READY_WAIT"
    local taints
    taints=$(node_taints)
    if [[ -n $taints ]]; then
        echo "The node carries taints ($taints); --no-taints did not take effect and lab pods would stay Pending." >&2
        return 1
    fi
    echo "k0s cluster is up: $(kube get nodes -o jsonpath='{.items[*].metadata.name}')"
}

cmd_check() {
    require_cluster
    wait_cluster_ready

    echo "--- k0s status ---"
    sudo "$K0S_BIN" status
    echo "--- nodes ---"
    kube get nodes -o wide
    local taints
    taints=$(node_taints)
    if [[ -n $taints ]]; then
        echo "The node carries taints ($taints); lab pods cannot schedule." >&2
        return 1
    fi

    echo "--- installed config ---"
    if ! sudo cmp -s "$K0S_CONFIG" "$K0S_INSTALLED_CONFIG"; then
        echo "$K0S_INSTALLED_CONFIG differs from $K0S_CONFIG; reinstall with k0s:cluster:down then up." >&2
        return 1
    fi
    echo "$K0S_INSTALLED_CONFIG matches $K0S_CONFIG"

    echo "--- system pods ---"
    kube -n kube-system get pods
    local version count
    version=$(kube get nodes -o jsonpath='{.items[*].status.nodeInfo.kubeletVersion}')
    count=$(kube -n kube-system get pods --no-headers | wc -l)
    echo "k0s cluster check passed: node $(kube get nodes -o jsonpath='{.items[*].metadata.name}') Ready on Kubernetes $version with $count kube-system pods Ready and no node taints."
}

cmd_down() {
    if [[ ! -x $K0S_BIN ]] || ! k0s_installed; then
        echo "No k0s installation found; nothing to remove."
        rm -f -- "$K0S_KUBECONFIG"
        return 0
    fi
    sudo "$K0S_BIN" stop
    sudo "$K0S_BIN" reset
    rm -f -- "$K0S_KUBECONFIG"
    if k0s_installed; then
        echo "k0s status still reports an installation after reset." >&2
        return 1
    fi
    echo "k0s reset complete; the local kubeconfig was removed."
    echo "k0s recommends a reboot before reinstalling on this host to clear leftover network state."
}

cmd_smoke() {
    [[ -x $K0S_BIN ]] || cmd_install_tools
    if k0s_installed; then
        echo "Refusing to run the smoke test: k0s is already installed on this host." >&2
        echo "Use k0s:cluster:check for a read-only check." >&2
        return 1
    fi
    smoke_cleanup() {
        local status=$?
        trap - EXIT
        if k0s_installed; then cmd_down || true; fi
        exit "$status"
    }
    trap smoke_cleanup EXIT
    cmd_up
    cmd_check
    trap - EXIT
    cmd_down
    echo "k0s cluster smoke test passed: created, checked, and removed one cluster."
}

cmd_verify() {
    if k0s_installed; then
        echo "Refusing to verify from zero: k0s is already installed on this host." >&2
        echo "Run k0s:cluster:down first, or check the running lab with k0s:cluster:check and k0s:envs:check." >&2
        return 1
    fi
    if cluster_reachable; then
        echo "Refusing to verify from zero: a cluster already answers with $K0S_KUBECONFIG." >&2
        return 1
    fi
    verify_cleanup() {
        local status=$?
        trap - EXIT
        if [[ $status -ne 0 ]]; then
            echo "From-zero verification failed; removing what this run created." >&2
            bash "$repo/scripts/k0s-envs.sh" teardown || true
            if k0s_installed; then cmd_down || true; fi
        fi
        exit "$status"
    }
    trap verify_cleanup EXIT

    cmd_state
    cmd_preflight
    cmd_install_tools
    cmd_up
    bash "$repo/scripts/k0s-envs.sh" build
    bash "$repo/scripts/k0s-envs.sh" deploy
    bash "$repo/scripts/k0s-envs.sh" check
    bash "$repo/scripts/k0s-envs.sh" teardown
    cmd_down
    cmd_state
    if cluster_reachable; then
        echo "The cluster still answers after teardown." >&2
        return 1
    fi
    echo "From-zero verification passed: one k0s cluster, ${K0S_ENVIRONMENTS// /, } each with $K0S_EXPECTED_REPLICAS pods, then a clean teardown."
}

case "${1:-}" in
    state) cmd_state ;;
    preflight) cmd_preflight ;;
    install-tools) cmd_install_tools ;;
    up) cmd_up ;;
    check) cmd_check ;;
    down) cmd_down ;;
    smoke) cmd_smoke ;;
    verify) cmd_verify ;;
    *) usage; exit 2 ;;
esac