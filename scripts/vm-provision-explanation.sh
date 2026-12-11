#!/usr/bin/env bash
cat <<'TEXT'
Objective: create a libvirt/KVM guest on this workstation to host the k0s track,
because the second physical host is gone. A cloud image is a finished disk, not
an installer, so the VM is created with --import and cloud-init.

Why KVM and not VirtualBox: /dev/kvm exists and the kernel modules are in-tree, so
there is no out-of-tree driver to rebuild after a kernel update, and no binary
translation overhead.

1. Report the host.
   Command: make vm-state / just vm-state / mise run vm:state
   Success: libvirtd active, network default active, disk and VM reported.
   Failure: libvirtd inactive, network absent, VM unknown. Nothing is changed.

2. Check everything the later steps need.
   Command: make vm-preflight
   Success: ends with "preflight passed: this host can create lab-k0s."
   An absent cloud-init file is not a failure here: the next step writes it.
   Failure: a line names what to fix. Common ones:
     libvirtd inactive      -> sudo systemctl start libvirtd
     network inactive       -> sudo virsh net-start default
     sudo needs a password  -> run sudo -v in this terminal, then retry
     cloud image not found  -> set VM_CLOUD_IMAGE to the downloaded file
     not qcow2              -> the source must be a cloud image, not an ISO

3. Write the cloud-init file from your SSH key.
   Command: make vm-user-data
   Success: "wrote <repo>/scripts/vm-user-data.yaml from <key>"
   Failure: no public key found; pass one: bash scripts/vm-provision.sh user-data ~/.ssh/id_ed25519.pub
   Note: the guest gets passwordless sudo because the k0s preflight requires sudo -n.
   The file is written once and never overwritten.

4. Stage the disk.
   Command: make vm-stage
   Success: "staged /var/lib/libvirt/images/lab-k0s.qcow2 at 40 GiB"
   Failure: sudo unavailable, or the image is not qcow2.
   It copies into the libvirt pool and resizes to 40 GiB, because the cloud image
   ships 3.5 GiB and the k0s preflight needs at least 10 GiB free on /var/lib.
   The pool path is the only place qemu can write and AppArmor allows by default.

5. Create the VM.
   Command: make vm-create
   Success: "created lab-k0s" and the guest address, or a message that the lease
   is not ready yet.
   Failure: the VM already exists, or no disk, or no user-data.
   It runs virt-install directly with --import. Never --location: that flag wants
   an install tree and fails against a .img. Never `sg libvirt -c virt-install ...`
   unquoted: sg takes one string, so every flag is swallowed and the VM is named
   vm1 with no memory, no disk, and no install method.

6. Read the guest address.
   Command: make vm-ip
   Success: one IPv4 address on stdout.
   Failure: no lease within VM_IP_WAIT seconds; inspect the console with
   virsh -c qemu:///system console lab-k0s

7. Continue with the k0s runbook inside the guest.
   See docs/phase-4-k0s-cluster-environments.md: preflight, install-tools, up,
   check, envs build/deploy/check.

8. Remove the VM when done.
   Command: VM_ASSUME_YES=yes make vm-destroy
   It destroys the domain and removes its storage. Nothing else is touched.

Groups: if virsh answers "Permission denied", the session lacks the libvirt
group. A new X terminal keeps the old groups; log out and back in once. The script
retries through sg on its own when the group is defined for the account.
TEXT
