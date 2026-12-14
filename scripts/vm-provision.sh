#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/vm-provision-common.sh
source "$repo/scripts/vm-provision-common.sh"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/vm-provision.sh {state|preflight|user-data|stage|create|start|ip|autostart|destroy}

  state       Report libvirt, the network, the image, the disk, the VM, and its IP.
  preflight   Check everything the other actions need. Read-only, exits 1 on a failure.
  user-data   Write the cloud-init file from an SSH public key.
  stage       Copy the cloud image into the libvirt pool and resize it (needs sudo).
  create      Create the VM with virt-install --import. Refuses an existing VM.
  start       Start an existing VM that is shut off. Reports the address after.
  autostart   Mark the VM to start when the host boots, or report that state.
  ip          Print the guest IPv4 address, waiting up to VM_IP_WAIT seconds.
  destroy     Undefine the VM and remove its disk. Needs VM_ASSUME_YES=yes.

A cloud image is a finished disk, not an install tree, so create uses --import.
--location is for installer media and fails against a .img file.

The script runs itself inside the libvirt group when the group is defined for this
account but missing from the current session; X terminals keep the old groups.
TEXT
}

fail() { echo "$*" >&2; return 1; }

need_cmd() {
    local missing=() c
    for c in "$@"; do command -v "$c" >/dev/null 2>&1 || missing+=("$c"); done
    ((${#missing[@]} == 0)) || fail "missing commands: ${missing[*]}"
}

detect_cloud_image() {
    if [[ -n $VM_CLOUD_IMAGE ]]; then
        [[ -f $VM_CLOUD_IMAGE ]] || { fail "VM_CLOUD_IMAGE does not exist: $VM_CLOUD_IMAGE"; return 1; }
        echo "$VM_CLOUD_IMAGE"
        return 0
    fi
    local candidate dir
    for dir in $VM_IMAGE_SEARCH_DIRS; do
        for candidate in "$dir"/*cloudimg*.img "$dir"/*.qcow2; do
            [[ -f $candidate ]] && { echo "$candidate"; return 0; }
        done
    done
    return 1
}

cmd_state() {
    echo "host: $(hostname)"
    echo "connect: $VM_CONNECT"
    echo "libvirtd: $(if libvirt_active; then echo active; else echo inactive; fi)"
    echo "network ($VM_NETWORK): $(network_state)"
    echo "vm ($VM_NAME): $(vm_state)"
    echo "pool dir: $VM_POOL_DIR ($(if [[ -w $VM_POOL_DIR ]]; then echo writable; else echo needs-sudo; fi))"
    echo "disk: $VM_DISK ($(if [[ -f $VM_DISK ]]; then echo present; else echo absent; fi))"
    if [[ -f $VM_DISK ]] && command -v qemu-img >/dev/null 2>&1; then
        echo "disk virtual size: $(qemu-img info "$VM_DISK" 2>/dev/null |
            awk '/virtual size/ {print $3" "$4}')"
    fi
    echo "cloud image: ${VM_CLOUD_IMAGE:-not set (stage will search common paths)}"
    echo "user-data: $(if [[ -f $VM_USER_DATA ]]; then echo present; else echo absent; fi)"
    local ip
    if ip=$(guest_ip) && [[ -n $ip ]]; then echo "guest ip: $ip"; else echo "guest ip: none yet"; fi
}

cmd_preflight() {
    local rc=0 image state
    need_cmd virsh virt-install qemu-img sudo systemctl || rc=1

    if libvirt_active; then
        echo "libvirtd: active"
    else
        echo "libvirtd: inactive; run sudo systemctl start libvirtd" >&2
        rc=1
    fi

    state=$(network_state)
    if [[ $state == active ]]; then
        echo "network $VM_NETWORK: active"
    else
        echo "network $VM_NETWORK: $state; run sudo virsh net-start $VM_NETWORK" >&2
        rc=1
    fi

    if group_ok; then
        echo "libvirt group: present in this session"
    else
        echo "libvirt group: missing from this session; the script will retry through sg" >&2
    fi

    if sudo -n true 2>/dev/null; then
        echo "sudo: non-interactive"
    else
        echo "sudo: needs a password; stage cannot run until you authenticate in this terminal" >&2
        rc=1
    fi

    if image=$(detect_cloud_image); then
        echo "cloud image: $image"
        if qemu-img info "$image" 2>/dev/null | grep -q 'file format: qcow2'; then
            echo "cloud image format: qcow2"
        else
            echo "cloud image: not qcow2, refusing to stage it" >&2
            rc=1
        fi
    else
        echo "cloud image: not found; set VM_CLOUD_IMAGE to the downloaded file" >&2
        rc=1
    fi

    if ((VM_MEMORY >= VM_MIN_MEMORY_MB)); then
        echo "memory: ${VM_MEMORY} MiB"
    else
        echo "memory: ${VM_MEMORY} MiB is below the ${VM_MIN_MEMORY_MB} MiB k0s needs" >&2
        rc=1
    fi

    if ((VM_DISK_GB >= VM_MIN_DISK_GB)); then
        echo "disk: ${VM_DISK_GB} GiB"
    else
        echo "disk: ${VM_DISK_GB} GiB is below the ${VM_MIN_DISK_GB} GiB k0s needs" >&2
        rc=1
    fi

    # user-data is produced by its own action after this check, and create refuses
    # without it, so its absence is a note here rather than a preflight failure.
    if [[ -f $VM_USER_DATA ]]; then
        echo "user-data: $VM_USER_DATA"
    else
        echo "user-data: absent; the user-data action writes it before create"
    fi

    if ((rc == 0)); then
        echo "preflight passed: this host can create $VM_NAME."
        return 0
    fi
    fail "preflight failed; fix the lines above before staging or creating."
}

cmd_user_data() {
    local key=${1:-} src
    if [[ -z $key ]]; then
        for src in "$HOME"/.ssh/id_ed25519.pub "$HOME"/.ssh/id_rsa.pub "$HOME"/.ssh/*.pub; do
            [[ -f $src ]] && { key=$src; break; }
        done
    fi
    [[ -n $key && -f $key ]] || fail "no SSH public key found; pass one as the second argument"
    if [[ -f $VM_USER_DATA ]]; then
        echo "user-data already exists at $VM_USER_DATA; remove it to regenerate"
        return 0
    fi
    mkdir -p "$(dirname -- "$VM_USER_DATA")"
    cat >"$VM_USER_DATA" <<EOF
#cloud-config
# Generated by scripts/vm-provision.sh from $key
hostname: $VM_NAME
users:
  - name: ${VM_GUEST_USER:-$(id -un)}
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - $(cat "$key")
package_update: true
packages: [curl, tar, git, ca-certificates, podman, uidmap]
resize_rootfs: true
EOF
    chmod 600 "$VM_USER_DATA"
    echo "wrote $VM_USER_DATA from $key"
    echo "sudo is passwordless inside the guest because the k0s preflight requires sudo -n."
}

cmd_stage() {
    local image
    image=$(detect_cloud_image) || fail "no cloud image found; set VM_CLOUD_IMAGE"
    if [[ -f $VM_DISK ]]; then
        echo "disk already staged at $VM_DISK; remove it to restage"
        return 0
    fi
    sudo -n true 2>/dev/null || fail "stage needs non-interactive sudo; run sudo -v in this terminal"
    sudo -n install -d -m 0711 "$VM_POOL_DIR"
    echo "copying $image to $VM_DISK"
    sudo -n cp -- "$image" "$VM_DISK"
    sudo -n qemu-img resize "$VM_DISK" "${VM_DISK_GB}G" >/dev/null
    local size
    size=$(sudo -n qemu-img info "$VM_DISK" | awk '/virtual size/ {print $3" "$4}')
    echo "staged $VM_DISK at $size"
    if ((VM_DISK_GB < VM_MIN_DISK_GB)); then
        fail "resized disk is smaller than the ${VM_MIN_DISK_GB} GiB k0s needs"
    fi
}

cmd_create() {
    local state
    state=$(vm_state)
    if [[ $state != absent ]]; then
        fail "$VM_NAME already exists ($state); use the destroy action first"
    fi
    [[ -f $VM_DISK ]] || fail "no disk at $VM_DISK; run the stage action first"
    [[ -f $VM_USER_DATA ]] || fail "no user-data at $VM_USER_DATA; run the user-data action first"
    [[ $(network_state) == active ]] || fail "network $VM_NETWORK is not active"
    if ((VM_DISK_GB < VM_MIN_DISK_GB)); then
        fail "VM_DISK_GB is below the ${VM_MIN_DISK_GB} GiB k0s needs"
    fi

    # virt-install is executed directly: sg is not involved, so the arguments
    # reach it. A single-string sg -c without quotes swallows every flag.
    virt-install \
        --connect "$VM_CONNECT" \
        --name "$VM_NAME" \
        --memory "$VM_MEMORY" \
        --vcpus "$VM_VCPUS" \
        --disk "$VM_DISK,bus=virtio" \
        --import \
        --osinfo "$VM_OSINFO" \
        --cloud-init "user-data=$VM_USER_DATA" \
        --network "network=$VM_NETWORK,model=virtio" \
        --graphics none \
        --noautoconsole

    echo "created $VM_NAME"
    cmd_ip || echo "the guest has no lease yet; run the ip action in a moment"
}

cmd_start() {
    local state
    state=$(vm_state)
    case $state in
        running) echo "$VM_NAME is already running" ;;
        absent) fail "no VM named $VM_NAME; run the create action first" ;;
        shut-off)
            v start "$VM_NAME" >/dev/null
            echo "started $VM_NAME"
            ;;
        *) fail "cannot start $VM_NAME in state: $state" ;;
    esac
    echo "console: virsh -c $VM_CONNECT console $VM_NAME  (leave with Ctrl-])"
    cmd_ip || echo "no lease yet; the guest is still booting"
}

cmd_autostart() {
    local state=${1:-on}
    [[ $(vm_state) == absent ]] && fail "no VM named $VM_NAME"
    if [[ $state == off ]]; then
        v autostart --disable "$VM_NAME" >/dev/null
        echo "autostart disabled for $VM_NAME"
        return 0
    fi
    v autostart "$VM_NAME" >/dev/null
    echo "autostart enabled for $VM_NAME; it starts when the host boots"
    echo "note: the host-level k0s inside the guest starts by itself, this only starts the VM."
}

cmd_ip() {
    local waited=0 ip
    while ((waited < VM_IP_WAIT)); do
        if ip=$(guest_ip) && [[ -n $ip ]]; then
            echo "$ip"
            return 0
        fi
        sleep 2
        waited=$((waited + 2))
    done
    fail "no guest lease after ${VM_IP_WAIT}s; run virsh -c $VM_CONNECT console $VM_NAME"
}

cmd_destroy() {
    [[ ${VM_ASSUME_YES:-no} == yes ]] || fail "destroy removes $VM_NAME and $VM_DISK; set VM_ASSUME_YES=yes"
    local state
    state=$(vm_state)
    if [[ $state == absent ]]; then
        echo "$VM_NAME does not exist"
    else
        [[ $state == running ]] && v destroy "$VM_NAME"
        v undefine "$VM_NAME" --remove-all-storage
        echo "removed $VM_NAME"
    fi
}

ensure_group "${BASH_SOURCE[0]}" "$@"

case "${1:-}" in
    state) cmd_state ;;
    preflight) cmd_preflight ;;
    user-data) shift; cmd_user_data "${1:-}" ;;
    stage) cmd_stage ;;
    create) cmd_create ;;
    start) cmd_start ;;
    autostart) shift; cmd_autostart "${1:-on}" ;;
    ip) cmd_ip ;;
    destroy) cmd_destroy ;;
    *) usage; exit 2 ;;
esac
