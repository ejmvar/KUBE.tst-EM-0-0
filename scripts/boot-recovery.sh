#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/boot-recovery-common.sh
source "$repo/scripts/boot-recovery-common.sh"
cd "$repo"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/boot-recovery.sh {state|check|enable|disable|run-unit}

  state     Report the runtime, linger, the unit, and both clusters read-only.
  check     Print the post-reboot verdict: pass, fail, or skip. Read-only.
  enable    Enable the kind cluster and, with K0S_ENABLED=yes, the k0s cluster,
            write the user unit, and enable linger when it is off.
  disable   Disable the user unit. Clusters and linger stay as they are.
  run-unit  Body the user unit runs at boot: start only the enabled clusters.

The unit is a user unit, not a system unit, because rootless Podman lives in the
user session. Without linger the user session does not start at boot and the unit
never runs, so enable also turns linger on.
TEXT
}

write_unit() {
    local bin_dir
    bin_dir=$(cd -- "$(dirname -- "$(command -v kind)")" && pwd)
    mkdir -p -- "$BOOT_UNIT_DIR" "$BOOT_STATE_DIR"
    cat >"$BOOT_UNIT_PATH" <<EOF
# Written by scripts/boot-recovery.sh; edit that script, not this file.
[Unit]
Description=Restore the em lab clusters this account enabled
Documentation=file://$repo/docs/phase-5-boot-recovery.md
After=default.target

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$repo
Environment=PATH=$bin_dir:/usr/local/bin:/usr/bin:/bin
Environment=KIND_EXPERIMENTAL_PROVIDER=$KIND_EXPERIMENTAL_PROVIDER
Environment=CLUSTER_NAME=$CLUSTER_NAME
Environment=BOOT_ENV_FILE=$BOOT_ENV_FILE
Environment=BOOT_LOG_FILE=$BOOT_LOG_FILE
# systemd opens the log before the body runs, so the boot path never needs tee.
StandardOutput=append:$BOOT_LOG_FILE
StandardError=append:$BOOT_LOG_FILE
ExecStart=/usr/bin/env bash $repo/scripts/boot-recovery.sh run-unit
TimeoutStartSec=$BOOT_START_TIMEOUT

[Install]
WantedBy=default.target
EOF
}

cmd_state() {
    echo "host: $(hostname)"
    echo "repository: $repo"
    echo "provider: $KIND_EXPERIMENTAL_PROVIDER"
    echo "kind cluster name: $CLUSTER_NAME"
    echo "runtime: $(runtime_state)"
    echo "linger: $(linger_state)"
    echo "unit path: $BOOT_UNIT_PATH"
    echo "unit file: $(if [[ -f $BOOT_UNIT_PATH ]]; then echo present; else echo absent; fi)"
    echo "unit enabled: $(unit_enabled_state)"
    echo "kind autostart: $(if boot_setting KIND_ENABLED; then echo enabled; else echo disabled; fi)"
    echo "k0s autostart: $(if boot_setting K0S_ENABLED; then echo enabled; else echo disabled; fi)"
    echo "kind cluster ($CLUSTER_NAME): $(kind_cluster_state)"
    echo "kind API (kind-$CLUSTER_NAME): $(kind_api_state)"
    echo "k0s binary: $(k0s_binary 2>/dev/null || echo absent)"
    echo "k0s service: $(k0s_service_state)"
    echo "k0s API: $(k0s_api_state)"
}

cmd_check() {
    boot_verdict
}

cmd_enable() {
    case "$KIND_EXPERIMENTAL_PROVIDER" in
        podman)
            if [[ $(runtime_state) != rootless-podman ]]; then
                echo 'enable needs rootless Podman; run the preflight and fix the runtime first' >&2
                exit 1
            fi
            ;;
        docker)
            echo 'enable targets rootless Podman; Docker needs a system unit and is out of scope here' >&2
            exit 1
            ;;
        *)
            echo "Unsupported KIND_EXPERIMENTAL_PROVIDER: $KIND_EXPERIMENTAL_PROVIDER" >&2
            exit 2
            ;;
    esac

    local kind_flag=no k0s_flag=no
    if [[ ${KIND_ENABLED:-yes} == yes ]]; then kind_flag=yes; fi
    if boot_setting K0S_ENABLED || [[ ${K0S_ENABLED:-no} == yes ]]; then k0s_flag=yes; fi

    mkdir -p -- "$BOOT_STATE_DIR"
    cat >"$BOOT_ENV_FILE" <<EOF
# Written by scripts/boot-recovery.sh; the user unit reads it at boot.
KIND_ENABLED=$kind_flag
K0S_ENABLED=$k0s_flag
EOF
    echo "Enabled clusters: kind=$kind_flag k0s=$k0s_flag ($BOOT_ENV_FILE)"

    write_unit
    echo "Wrote $BOOT_UNIT_PATH"

    if [[ $(linger_state) != enabled ]]; then
        if ! loginctl enable-linger "$(id -un)"; then
            echo "loginctl enable-linger $(id -un) failed; linger must be enabled by the host administrator" >&2
            exit 1
        fi
        echo "Enabled linger for $(id -un)"
    fi
    if [[ $(linger_state) != enabled ]]; then
        echo 'linger is still off; the unit will not start at boot until it is enabled' >&2
        exit 1
    fi

    systemctl --user daemon-reload
    systemctl --user enable --now "$BOOT_UNIT_NAME"
    systemctl --user --no-pager --lines=0 status "$BOOT_UNIT_NAME" || true
    if [[ $kind_flag == yes ]]; then
        bash "$repo/scripts/boot-recovery.sh" check || true
    fi
    echo "Autostart enabled: $BOOT_UNIT_NAME at boot and in the current session."
}

cmd_disable() {
    if [[ ! -f $BOOT_UNIT_PATH ]]; then
        echo "No unit at $BOOT_UNIT_PATH; nothing to disable." 
        return 0
    fi
    systemctl --user disable --now "$BOOT_UNIT_NAME" 2>/dev/null || true
    rm -f -- "$BOOT_UNIT_PATH"
    systemctl --user daemon-reload
    echo "Autostart disabled; clusters and linger were left unchanged."
}

cmd_run_unit() {
    mkdir -p -- "$BOOT_STATE_DIR"
    echo "=== boot recovery started: $(date -Is) ==="
    local status=0
    if boot_setting KIND_ENABLED; then
        echo "--- kind: up"
        bash "$repo/scripts/kind-lab.sh" up || status=1
        echo "--- kind: check"
        bash "$repo/scripts/kind-lab.sh" check || status=1
    else
        echo '--- kind: not enabled for autostart'
    fi
    if boot_setting K0S_ENABLED; then
        echo "--- k0s: ensure started"
        if [[ $(k0s_service_state) == installed ]]; then
            sudo -n "$(k0s_binary)" start || status=1
        else
            echo 'k0s is enabled for autostart but its service is not installed; run k0s-cluster-up' >&2
            status=1
        fi
    else
        echo '--- k0s: not enabled for autostart'
    fi
    if ((status == 0)); then
        echo "=== boot recovery finished: $(date -Is) ==="
        return 0
    fi
    echo "=== boot recovery failed: $(date -Is) (log: $BOOT_LOG_FILE) ==="
    return 1
}

case "${1:-}" in
    state) cmd_state ;;
    check) cmd_check ;;
    enable) cmd_enable ;;
    disable) cmd_disable ;;
    run-unit) cmd_run_unit ;;
    *) usage; exit 2 ;;
esac
