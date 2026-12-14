# Manual VM trail

These are the hand-written steps used to bring up the `lab-k0s` guest before the
workflow existed. They are kept as the record of what was actually typed, including
the failure in `00-INSTALL-qemu_virt-06--create_vm--ERR-LOG.sh`.

**The maintained path is [`scripts/vm-provision.sh`](../scripts/vm-provision.sh)**,
exposed as `make vm-*`, `just vm-*`, and `mise run vm:*`, and documented in
[`docs/phase-6-lab-vm.md`](../docs/phase-6-lab-vm.md). Prefer it over these files:
it refuses unsafe states, it re-executes itself through `sg` when the session lacks
the `libvirt` group, and a stubbed suite covers its branches.

What this trail shows, in order:

| File | Step |
|---|---|
| `00-INSTALL-qemu_virt-01.sh` | install the KVM/libvirt packages |
| `00-INSTALL-qemu_virt-02-create-setup-libvirt-NATnet-.sh` | start libvirtd and the NAT network |
| `00-INSTALL-qemu_virt-03--img_cp_resize.sh` | copy the cloud image into the pool and resize it |
| `00-INSTALL-qemu_virt-04--ssh_ky_for_this.sh` | create the SSH key |
| `00-INSTALL-qemu_virt-05--user_data-config.sh` | draft the cloud-init file |
| `00-INSTALL-qemu_virt-06--create_vm--ERR-LOG.sh` | the failing attempt: `--location` against a cloud image |
| `00-INSTALL-qemu_virt-06--create_vm.sh` | the corrected attempt with `--import` |
| `00-INSTALL-qemu_virt-06-list_vm_ids.sh` | list the `virt-install --osinfo` names |
| `user-data.yaml` | the cloud-init body, kept inside a heredoc wrapper |

`mise-generate-github=action.sh` is unrelated to the VM and was already in this
directory; it is kept to avoid losing the file.
