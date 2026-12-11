#!/usr/bin/env bash

# Shared settings and helpers for the lab VM that hosts the k0s track.
# Source scripts/env-load.sh first; it defines $repo.
#
# Nothing here mutates the host at source time.

VM_NAME=${VM_NAME:-lab-k0s}
VM_MEMORY=${VM_MEMORY:-8192}
VM_VCPUS=${VM_VCPUS:-4}
VM_DISK_GB=${VM_DISK_GB:-40}
VM_OSINFO=${VM_OSINFO:-ubuntu24.04}
VM_NETWORK=${VM_NETWORK:-default}
VM_GUEST_USER=${VM_GUEST_USER:-}
VM_POOL_DIR=${VM_POOL_DIR:-/var/lib/libvirt/images}
VM_DISK=${VM_DISK:-$VM_POOL_DIR/$VM_NAME.qcow2}
VM_CLOUD_IMAGE=${VM_CLOUD_IMAGE:-}
VM_IMAGE_SEARCH_DIRS=${VM_IMAGE_SEARCH_DIRS:-$HOME/Downloads /W/ISOS.Kiosk}
VM_USER_DATA=${VM_USER_DATA:-$repo/scripts/vm-user-data.yaml}
VM_CONNECT=${VM_CONNECT:-qemu:///system}
VM_IP_WAIT=${VM_IP_WAIT:-120}

# k0s refuses to install on a host with less than this, so the guest must match.
VM_MIN_MEMORY_MB=${VM_MIN_MEMORY_MB:-4096}
VM_MIN_DISK_GB=${VM_MIN_DISK_GB:-10}

v() { virsh -c "$VM_CONNECT" "$@"; }

libvirt_active() {
    command -v systemctl >/dev/null 2>&1 || return 1
    systemctl is-active --quiet libvirtd
}

# network_state prints active, inactive or absent.
network_state() {
    local out
    command -v virsh >/dev/null 2>&1 || { echo absent; return 0; }
    if ! out=$(v net-info "$VM_NETWORK" 2>/dev/null); then
        echo absent
        return 0
    fi
    if grep -qE '^Active:[[:space:]]+yes' <<<"$out"; then echo active; else echo inactive; fi
}

# vm_state prints running, shut-off, absent or unknown.
vm_state() {
    local out
    command -v virsh >/dev/null 2>&1 || { echo unknown; return 0; }
    if ! out=$(v domstate "$VM_NAME" 2>/dev/null); then
        echo absent
        return 0
    fi
    case $out in
        running) echo running ;;
        "shut off") echo shut-off ;;
        *) echo unknown ;;
    esac
}

# guest_ip prints the first IPv4 lease, or nothing while there is none.
guest_ip() {
    local out
    out=$(v domifaddr "$VM_NAME" --source lease 2>/dev/null) || return 1
    awk '/ipv4/ {split($4, a, "/"); print a[1]; exit}' <<<"$out"
}

# group_ok reports whether this session already carries the libvirt group.
group_ok() {
    [[ ${VM_SKIP_GROUP_CHECK:-no} == yes ]] && return 0
    id -nG | tr ' ' '\n' | grep -qx libvirt
}

# ensure_group re-executes this script inside the libvirt group when the group is
# defined for this account but missing from the current session. X terminals keep
# the groups of the session that started them, so a new terminal is not enough.
ensure_group() {
    local self=$1
    shift
    group_ok && return 0
    if getent group libvirt | grep -qE "(^|[:,])$(id -un)(,|$)"; then
        if command -v sg >/dev/null 2>&1 && sg libvirt -c true 2>/dev/null; then
            printf -v quoted 'bash %q' "$self"
            local arg
            for arg in "$@"; do printf -v arg ' %q' "$arg"; quoted+=$arg; done
            exec sg libvirt -c "$quoted"
        fi
    fi
    echo "this session lacks the libvirt group; log out and back in, then rerun" >&2
    return 1
}

human_gib() {
    awk -v kb="$1" 'BEGIN {printf "%.1f GiB", kb/1024/1024}'
}
