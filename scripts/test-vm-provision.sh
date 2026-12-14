#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

export CALLS="$scratch/calls"
export PATH="$scratch/bin:$PATH"
export VM_NAME=lab-test
export VM_POOL_DIR="$scratch/pool"
export VM_DISK="$VM_POOL_DIR/lab-test.qcow2"
export VM_USER_DATA="$scratch/user-data.yaml"
export VM_CLOUD_IMAGE="$scratch/fixtures/ubuntu-24.04-server-cloudimg-amd64.img"
export VM_IMAGE_SEARCH_DIRS="$scratch/fixtures"
export VM_SKIP_GROUP_CHECK=yes
export VM_IP_WAIT=4
mkdir -p "$scratch/bin" "$scratch/fixtures" "$VM_POOL_DIR"
: >"$CALLS"
cases=0

# A stand-in cloud image: only its reported format matters here.
printf 'not a real image\n' >"$VM_CLOUD_IMAGE"

cat >"$scratch/bin/virsh" <<'SH'
#!/usr/bin/env bash
printf 'virsh %s\n' "$*" >>"$CALLS"
args=("$@"); cmd=${args[2]:-}
case $cmd in
    net-info)
        [[ ${STUB_NETWORK:-active} == absent ]] && exit 1
        printf 'Name: default\nActive: %s\n' "$([[ ${STUB_NETWORK:-active} == active ]] && echo yes || echo no)"
        ;;
    domstate)
        [[ ${STUB_VM:-absent} == absent ]] && exit 1
        # virsh prints "shut off" with a space; keep the stub faithful.
        [[ ${STUB_VM_STATE:-running} == shut-off ]] && { echo 'shut off'; exit 0; }
        echo "${STUB_VM_STATE:-running}"
        ;;
    domifaddr)
        [[ ${STUB_IP:-} == '' ]] && exit 1
        # Real format: Name, MAC address, Protocol, Address.
        printf ' Name   MAC address          Protocol   Address\n'
        printf ' vnet0  52:54:00:1e:0b:9a    ipv4       192.168.122.42/24\n'
        ;;
    destroy|undefine) printf 'handled %s\n' "$cmd" >>"$CALLS" ;;
esac
exit 0
SH

cat >"$scratch/bin/systemctl" <<'SH'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$CALLS"
[[ ${STUB_LIBVIRTD:-active} == active ]]
SH

cat >"$scratch/bin/qemu-img" <<'SH'
#!/usr/bin/env bash
printf 'qemu-img %s\n' "$*" >>"$CALLS"
case "$1" in
    info)
        printf 'image: x\nfile format: qcow2\nvirtual size: %s (1 bytes)\ndisk size: 1\n' "${STUB_SIZE:-40 GiB}"
        ;;
    resize) exit 0 ;;
esac
exit 0
SH

cat >"$scratch/bin/virt-install" <<'SH'
#!/usr/bin/env bash
printf 'virt-install %s\n' "$*" >>"$CALLS"
exit "${STUB_VIRTINSTALL_EXIT:-0}"
SH

cat >"$scratch/bin/sudo" <<'SH'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$CALLS"
[[ ${1:-} == -n ]] && shift
if [[ ${1:-} == true ]]; then
    [[ ${STUB_SUDO:-yes} == yes ]] && exit 0
    exit 1
fi
exec "$@"
SH

cat >"$scratch/bin/cp" <<'SH'
#!/usr/bin/env bash
printf 'cp %s\n' "$*" >>"$CALLS"
while [[ ${1:-} == -- ]]; do shift; done
[[ ${1:-} == -n ]] && shift
exit 0
SH

chmod +x "$scratch/bin/"*
reset_stubs() {
    : >"$CALLS"
    export STUB_LIBVIRTD=active STUB_NETWORK=active STUB_VM=absent STUB_VM_STATE=running STUB_SUDO=yes STUB_IP=192.168.122.42
    rm -f "$VM_DISK" "$VM_USER_DATA"
}
reset_stubs
run() { bash "$repo/scripts/vm-provision.sh" "$@"; }

# 1. state reports the host, libvirt, the network, the disk, and the VM.
run state >"$scratch/out"
grep -Fq 'libvirtd: active' "$scratch/out"
grep -Fq 'network (default): active' "$scratch/out"
grep -Fq "vm ($VM_NAME): absent" "$scratch/out"
grep -Fq 'disk: '"$VM_DISK"' (absent)' "$scratch/out"
cases=$((cases + 1))

# 2. preflight passes without user-data, because a later action writes it, and
#    it still names the file it will look for.
run preflight >"$scratch/out"
grep -Fq 'user-data: absent; the user-data action writes it before create' "$scratch/out"
grep -Fq "preflight passed: this host can create $VM_NAME." "$scratch/out"
cases=$((cases + 1))

# 3. user-data is generated from a key, with passwordless sudo for the preflight.
printf 'ssh-ed25519 AAAATESTKEY lab\n' >"$scratch/key.pub"
run user-data "$scratch/key.pub" >"$scratch/out"
test -f "$VM_USER_DATA"
grep -Fq 'ssh-ed25519 AAAATESTKEY lab' "$VM_USER_DATA"
grep -Fq 'sudo: ALL=(ALL) NOPASSWD:ALL' "$VM_USER_DATA"
grep -Fq 'hostname: lab-test' "$VM_USER_DATA"
cases=$((cases + 1))

# 4. user-data never overwrites an existing file.
before=$(md5sum <"$VM_USER_DATA")
run user-data "$scratch/key.pub" >"$scratch/out"
grep -Fq 'already exists' "$scratch/out"
test "$before" = "$(md5sum <"$VM_USER_DATA")"
cases=$((cases + 1))

# 5. preflight passes once everything is in place.
run preflight >"$scratch/out"
grep -Fq "preflight passed: this host can create $VM_NAME." "$scratch/out"
cases=$((cases + 1))

# 6. preflight refuses a disk smaller than k0s needs.
if VM_DISK_GB=5 run preflight >"$scratch/out" 2>&1; then
    echo 'preflight must reject a disk below the k0s minimum' >&2
    exit 1
fi
grep -Fq 'below the 10 GiB k0s needs' "$scratch/out"
cases=$((cases + 1))

# 7. preflight refuses an inactive libvirt service and an inactive network.
if STUB_LIBVIRTD=inactive run preflight >"$scratch/out" 2>&1; then
    echo 'preflight must fail when libvirtd is inactive' >&2
    exit 1
fi
grep -Fq 'libvirtd: inactive' "$scratch/out"
if STUB_NETWORK=inactive run preflight >"$scratch/out" 2>&1; then
    echo 'preflight must fail when the network is inactive' >&2
    exit 1
fi
grep -Fq 'network default: inactive' "$scratch/out"
reset_stubs
run user-data "$scratch/key.pub" >/dev/null
cases=$((cases + 1))

# 8. stage copies into the pool and resizes, both through sudo.
run stage >"$scratch/out"
grep -Fq "sudo -n cp -- $VM_CLOUD_IMAGE $VM_DISK" "$CALLS"
grep -Fq "sudo -n qemu-img resize $VM_DISK 40G" "$CALLS"
grep -Fq 'staged ' "$scratch/out"
cases=$((cases + 1))

# 9. stage refuses without non-interactive sudo.
if STUB_SUDO=no run stage >"$scratch/out" 2>&1; then
    echo 'stage must refuse when sudo needs a password' >&2
    exit 1
fi
grep -Fq 'stage needs non-interactive sudo' "$scratch/out"
cases=$((cases + 1))

# 10. stage refuses source media that is not qcow2.
printf 'plain iso\n' >"$scratch/fixtures/notqcow.qcow2"
cat >"$scratch/bin/qemu-img" <<'SH'
#!/usr/bin/env bash
printf 'qemu-img %s\n' "$*" >>"$CALLS"
[[ $1 == info ]] && { printf 'file format: raw\n'; exit 0; }
exit 0
SH
chmod +x "$scratch/bin/qemu-img"
if VM_CLOUD_IMAGE="$scratch/fixtures/notqcow.qcow2" run preflight >"$scratch/out" 2>&1; then
    echo 'preflight must reject a non-qcow2 image' >&2
    exit 1
fi
grep -Fq 'not qcow2' "$scratch/out"
reset_stubs
run user-data "$scratch/key.pub" >/dev/null
cases=$((cases + 1))

# 11. create runs virt-install with every argument and no --location.
printf 'qcow2\n' >"$VM_DISK"
run create >"$scratch/out"
grep -Fq -- '--import' "$CALLS"
grep -Fq -- "--name $VM_NAME" "$CALLS"
grep -Fq -- '--memory 8192' "$CALLS"
grep -Fq -- "--osinfo ubuntu24.04" "$CALLS"
grep -Fq -- "--disk $VM_DISK,bus=virtio" "$CALLS"
grep -Fq -- '--cloud-init user-data=' "$CALLS"
if grep -Fq -- '--location' "$CALLS"; then
    echo 'create must not use --location against a cloud image' >&2
    exit 1
fi
cases=$((cases + 1))

# 12. create refuses an existing VM instead of redefining it.
: >"$CALLS"
if STUB_VM=present STUB_VM_STATE=running run create >"$scratch/out" 2>&1; then
    echo 'create must refuse an existing VM' >&2
    exit 1
fi
grep -Fq 'already exists' "$scratch/out"
if grep -Fq 'virt-install ' "$CALLS"; then
    echo 'create must not run virt-install over an existing VM' >&2
    exit 1
fi
reset_stubs
printf 'qcow2\n' >"$VM_DISK"
run user-data "$scratch/key.pub" >/dev/null
cases=$((cases + 1))

# 13a. create refuses when user-data is absent, even with a disk in place.
printf 'qcow2\n' >"$VM_DISK"
rm -f "$VM_USER_DATA"
if run create >"$scratch/out" 2>&1; then
    echo 'create must refuse without user-data' >&2
    exit 1
fi
grep -Fq 'run the user-data action first' "$scratch/out"
run user-data "$scratch/key.pub" >/dev/null
cases=$((cases + 1))

# 13. create refuses without a staged disk.
rm -f "$VM_DISK"
if run create >"$scratch/out" 2>&1; then
    echo 'create must refuse without a disk' >&2
    exit 1
fi
grep -Fq 'run the stage action first' "$scratch/out"
cases=$((cases + 1))

# 14. ip prints the lease.
run ip >"$scratch/out"
grep -Fqx '192.168.122.42' "$scratch/out"
cases=$((cases + 1))

# 15. ip fails after the timeout when there is no lease.
if STUB_IP='' VM_IP_WAIT=0 run ip >"$scratch/out" 2>&1; then
    echo 'ip must fail when no lease appears' >&2
    exit 1
fi
grep -Fq 'no guest lease' "$scratch/out"
cases=$((cases + 1))

# 16. destroy refuses without the explicit confirmation.
if run destroy >"$scratch/out" 2>&1; then
    echo 'destroy must refuse without VM_ASSUME_YES' >&2
    exit 1
fi
grep -Fq 'set VM_ASSUME_YES=yes' "$scratch/out"
if grep -Fq 'undefine' "$CALLS"; then
    echo 'destroy must not touch the VM without confirmation' >&2
    exit 1
fi
cases=$((cases + 1))

# 17. destroy undefines and removes the storage when confirmed.
STUB_VM=present STUB_VM_STATE=running VM_ASSUME_YES=yes run destroy >"$scratch/out"
grep -Fq 'removed lab-test' "$scratch/out"
grep -Fq 'undefine' "$CALLS"
grep -Fq -- '--remove-all-storage' "$CALLS"
cases=$((cases + 1))

# 18. state reports a running VM and its lease, not only the absent case.
reset_stubs
STUB_VM=present STUB_VM_STATE=running run state >"$scratch/out"
grep -Fq "vm ($VM_NAME): running" "$scratch/out"
grep -Fq 'guest ip: 192.168.122.42' "$scratch/out"
cases=$((cases + 1))

# 19. an unknown action prints usage and changes nothing.
reset_stubs
if run invalid >"$scratch/out" 2>&1; then
    echo 'an unknown action must fail' >&2
    exit 1
fi
grep -Fq 'Usage: bash scripts/vm-provision.sh' "$scratch/out"
test ! -s "$CALLS"
cases=$((cases + 1))

# 20. start refuses a VM that does not exist.
reset_stubs
if run start >"$scratch/out" 2>&1; then
    echo 'start must refuse an absent VM' >&2
    exit 1
fi
grep -Fq 'run the create action first' "$scratch/out"
cases=$((cases + 1))

# 21. start boots a shut-off VM and shows how to follow the console.
reset_stubs
: >"$CALLS"
STUB_VM=present STUB_VM_STATE=shut-off run start >"$scratch/out"
grep -Fq "started $VM_NAME" "$scratch/out"
grep -Fq 'virsh' "$CALLS" && grep -Fq ' start ' "$CALLS"
grep -Fq 'console: virsh -c ' "$scratch/out"
grep -Fq "console $VM_NAME" "$scratch/out"
cases=$((cases + 1))

# 22. start is a no-op on a running VM: it must not restart it.
reset_stubs
: >"$CALLS"
STUB_VM=present STUB_VM_STATE=running run start >"$scratch/out"
grep -Fq 'already running' "$scratch/out"
if grep -Fq ' start ' "$CALLS"; then
    echo 'start must not restart a running VM' >&2
    exit 1
fi
cases=$((cases + 1))

# 23. autostart marks the VM for the host boot, and off disables it.
reset_stubs
: >"$CALLS"
STUB_VM=present run autostart >"$scratch/out"
grep -Fq "autostart enabled for $VM_NAME" "$scratch/out"
grep -Fq 'autostart lab-test' "$CALLS"
: >"$CALLS"
STUB_VM=present run autostart off >"$scratch/out"
grep -Fq "autostart disabled for $VM_NAME" "$scratch/out"
grep -Fq 'autostart --disable lab-test' "$CALLS"
cases=$((cases + 1))

# 24. autostart refuses an absent VM instead of inventing one.
reset_stubs
if run autostart >"$scratch/out" 2>&1; then
    echo 'autostart must refuse an absent VM' >&2
    exit 1
fi
grep -Fq "no VM named $VM_NAME" "$scratch/out"
cases=$((cases + 1))

echo "$cases vm provision cases passed"
