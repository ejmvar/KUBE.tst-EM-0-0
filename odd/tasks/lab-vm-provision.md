# Lab VM for the k0s track

Feature: create, inspect, and remove the libvirt/KVM guest that hosts the k0s
track, because the second physical host is gone. Exposed through mise, Make, and
Just, with a read-only explanation script and a runbook.
Branch: `feat/lab-vm-provision`, based on `origin/main`.

## Specs

S1. "murio el acer, quiero dar de alta una vm"
S2. "sugiere si hay alguna alternativa mas liviana que virtualbox" — answered with
    KVM/libvirt: `/dev/kvm` and the in-tree modules are present on this host.
S3. "1 crear los scripts / 2 yo los ejecuto, dame los pasos detallados" — scripts in
    `scripts/`, exposed through the three runners, documented per step.

## Tasks

- [x] T1 (S1, S2) Read-only probes and lifecycle actions:
      `scripts/vm-provision-common.sh`, `scripts/vm-provision.sh`.
      Route: inline. Evidence: L3.
- [x] T2 (S1, S3) Explanation script, mise tasks, Make and Just recipes.
      Route: inline. Evidence: L3.
- [x] T3 (S1) Tests: `scripts/test-vm-provision.sh`, 20 stubbed cases.
      Route: inline. Evidence: L3, L4.
- [x] T4 (S3) Runbook `docs/phase-6-lab-vm.md` plus the README entry.
      Route: inline. Evidence: L3.
- [x] T5 (S1) Live creation of the guest on qq-l230.
      Route: the user ran the scripted steps. Evidence: L6.
- [x] T6 (S1) Manual trail preserved under `vm-virt/` with its README and the
      recorded transcript. Route: inline. Evidence: L6.

## Log

L1. (user, verbatim)
    "murio el acer, quiero dar de alta una vm : sugiere si hay alguna alternativa
    mas liviana que virtualbox"

L2. (user, verbatim)
    "1 crear los scripts / 2 yo los ejecuto, dame los pasos detallados"

L3. (evidence) `bash scripts/test-vm-provision.sh` -> "20 vm provision cases
    passed". `shellcheck 0.11.0 -S warning -x -P scripts` clean on all four
    scripts. Runner parity: 9 mise tasks, 9 Make recipes, 9 Just recipes. The
    other suites stay green: 21 boot, 22 k0s cluster, 13 k0s envs.

L4. (defects found while building, all fixed)
    - `detect_cloud_image` returned success without printing the path, so `stage`
      ran `cp --` with an empty source. Caught by the stubbed suite.
    - A test stub used an unrealistic `domifaddr` layout without the MAC column.
    - The first live run showed `preflight` failing on the cloud-init file that a
      later step generates, making the documented step order impossible. An
      absent user-data is now a note; `create` stays the step that refuses.

L5. (user, verbatim, root cause of the failed manual attempt)
    "sg libvirt -c virt-install --name lab-k0s --memory 8192 ..." produced
    "Using default --name vm1" and "An install method must be specified".
    `sg -c` takes one string, so every flag went to `sg` and virt-install ran with
    no arguments. `--location` was also wrong: a cloud image is a finished disk,
    so the workflow uses `--import`.

L6. (evidence, live) `virt-install --import` printed `created lab-k0s` and the
    guest answered at 192.168.122.81 on 2026-12-11. Guest: Ubuntu 24.04.5 LTS,
    cgroup2fs, sudo -n ok, cloud-init done, podman present, 7.8 GiB RAM, 35.7 GiB
    free on /var/lib. Transcript and the failing attempt are in
    vm-virt/00-INSTALL-qemu_virt-07--live-create-evidence.md.

L7. (note) In the sandbox that produced these commits, `sg` fails with
    "setgroups: Operation not permitted", so the script's group retry cannot work
    there and it reports the re-login message instead. In a normal terminal the
    retry works. The k0s cluster is still unproven; the guest was verified over
    SSH without writing to known_hosts.

L8. (correction, user) The reboots here were guest reboots, not host reboots:
    "hice manualmente mise r vm:autostart y luego en guest sudo reboot". An earlier
    version of this entry claimed autostart had been proven by a host reboot; it was
    wrong. `vm:autostart` sets a host-level property and can only take effect when
    the host boots, so a guest reboot does not exercise it. Autostart stays unproven
    until a host reboot happens without a manual start.
