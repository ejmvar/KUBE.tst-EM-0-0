# Phase 6: a libvirt/KVM guest for the k0s track

**Goal:** create a Linux guest on this workstation that can host the
[Phase 4 k0s cluster](phase-4-k0s-cluster-environments.md), because the second
physical host is gone. The guest needs its own kernel, systemd, `cgroup v2` and a
real reboot, so a container is not a substitute.

**Why KVM instead of VirtualBox:** `/dev/kvm` exists and the modules are in-tree.
There is no out-of-tree driver to rebuild after a kernel update and no binary
translation overhead. VirtualBox works, but it costs more to keep alive and buys
nothing here.

## Requirements

| Item | Value | Why |
|---|---|---|
| `qemu-system-x86`, `libvirt-daemon-system`, `virtinst`, `libosinfo-bin` | installed | the VM, the API, and `virt-install` |
| VT-x or AMD-V plus `/dev/kvm` | present | hardware acceleration |
| A cloud image (qcow2) | e.g. Ubuntu 24.04 server cloud image | a finished disk, not an installer |
| Guest memory | ≥ 4096 MiB, 8192 recommended | k0s preflight minimum |
| Guest disk | ≥ 10 GiB, 40 recommended | k0s preflight minimum on `/var/lib` |
| `sudo` in this terminal | `sudo -v` | staging writes to `/var/lib/libvirt/images` |

Install the tooling with the host package manager; this repository does not
install system packages.

## Runner map

Each Make and Just recipe uses hyphens where the mise task uses colons.

| Action | mise | Make | Just |
| --- | --- | --- | --- |
| Explain (read-only) | `mise run vm:explanation` | `make vm-explanation` | `just vm-explanation` |
| Report everything | `mise run vm:state` | `make vm-state` | `just vm-state` |
| Check prerequisites | `mise run vm:preflight` | `make vm-preflight` | `just vm-preflight` |
| Write cloud-init | `mise run vm:user-data` | `make vm-user-data` | `just vm-user-data` |
| Stage and resize the disk | `mise run vm:stage` | `make vm-stage` | `just vm-stage` |
| Create the VM | `mise run vm:create` | `make vm-create` | `just vm-create` |
| Start a shut-off VM | `mise run vm:start` | `make vm-start` | `just vm-start` |
| Autostart with the host | `mise run vm:autostart` | `make vm-autostart` | `just vm-autostart` |
| Read the guest address | `mise run vm:ip` | `make vm-ip` | `just vm-ip` |
| Remove the VM | `mise run vm:destroy` | `make vm-destroy` | `just vm-destroy` |
| Test without a VM | `mise run vm:test` | `make vm-test` | `just vm-test` |

The [explanation script](../scripts/vm-provision-explanation.sh) prints the same
order with its success and failure signals.

## Step 1: report the host

**Objective.** See what exists before changing anything.

**Do it.** `make vm-state`.

**Verify it worked.** Expect one line per fact: `libvirtd`, `network (default)`,
`vm (lab-k0s)`, `pool dir`, `disk`, `cloud image`, `user-data`, `guest ip`.
Read-only.

## Step 2: run the preflight

**Objective.** Prove the later steps can work, without changing anything.

**Do it.** `make vm-preflight`.

**Verify it worked.** The last line is
`preflight passed: this host can create lab-k0s.` Each earlier line states a
fact. Fix the named failure and rerun:

| Line | Fix |
|---|---|
| `libvirtd: inactive` | `sudo systemctl start libvirtd` |
| `network default: inactive` | `sudo virsh net-start default` |
| `network default: absent` | `sudo virsh net-define /usr/share/libvirt/networks/default.xml` |
| `sudo: needs a password` | run `sudo -v` in the same terminal |
| `cloud image: not found` | export `VM_CLOUD_IMAGE=/path/to/cloudimg.img` |
| `not qcow2` | you downloaded an ISO; this workflow needs a cloud image |
| disk or memory below minimum | raise `VM_DISK_GB` or `VM_MEMORY` |

An absent cloud-init file is **not** a preflight failure: the user-data action
writes it afterwards, and `create` is the step that refuses without it. Expect the
line `user-data: absent; the user-data action writes it before create` on a first
run.

If `virsh` itself answers `Permission denied`, this session lacks the `libvirt`
group. A new X terminal keeps the groups of the session that started it, so log
out and back in once. The script retries through `sg` on its own when the group is
defined for the account.

## Step 3: write the cloud-init file

**Objective.** Give the guest a user, your SSH key, and passwordless `sudo`.

**Do it.** `make vm-user-data`, or name the key explicitly:
`bash scripts/vm-provision.sh user-data ~/.ssh/id_ed25519.pub`.

**Verify it worked.** `wrote <repo>/scripts/vm-user-data.yaml from <key>`. The
file is written once and never overwritten; delete it to regenerate.
Passwordless `sudo` is deliberate: the k0s preflight refuses a host where
`sudo -n` fails.

`scripts/vm-user-data.yaml` is generated, not tracked. It contains your public key
only.

## Step 4: stage and resize the disk

**Objective.** Put a copy of the cloud image where qemu can use it, at 40 GiB.

**Do it.** `make vm-stage`.

**Verify it worked.** `staged /var/lib/libvirt/images/lab-k0s.qcow2 at 40 GiB`.

Two reasons for this step. The cloud image ships about 3.5 GiB and the k0s
preflight needs at least 10 GiB free on `/var/lib`. And
`/var/lib/libvirt/images` is the path qemu may write and AppArmor allows by
default; pointing a disk at `/W/...` invites a permission failure.

## Step 5: create the VM

**Objective.** Boot the staged disk with cloud-init applied.

**Do it.** `make vm-create`.

**Verify it worked.** `created lab-k0s`, then either the guest address or a note
that the lease is not ready yet.

This step is where a hand-written command usually breaks:

- `--location` expects an install tree and fails against a cloud image. A cloud
  image is a finished disk, so the workflow uses `--import`.
- `sg libvirt -c virt-install --name ... ` without quoting hands every flag to
  `sg`, not to `virt-install`. The result is a VM named `vm1` with no memory, no
  disk, and no install method. The script calls `virt-install` directly and
  re-executes itself inside `sg` only when the group is missing.

## Step 6: read the guest address

**Objective.** Get the IPv4 address to connect to.

**Do it.** `make vm-ip`.

**Verify it worked.** One address on stdout. If it fails,
`virsh -c qemu:///system console lab-k0s` shows the boot. First boot runs
cloud-init, which installs packages; give it a minute.

## Step 6b: bring the guest back after a reboot

**Objective.** Start the domain again and follow its boot when SSH stops answering.

**Do it.** `make vm-state` first, then `make vm-start` if it reports `shut-off`.

**Verify it worked.** `started lab-k0s`, then the console hint and the address. If
there is no lease yet, `virsh -c qemu:///system console lab-k0s` shows the boot
itself; leave that console with `Ctrl-]`.

A libvirt domain does not start with the host unless it was marked:

```bash
make vm-autostart            # starts the VM when the host boots
make vm-autostart VM_OFF=1   # or: virsh autostart --disable lab-k0s
```

Autostarting the VM is not the same as restarting k0s inside it: k0s installs its
own system unit and comes back on its own once the guest is running.

**Failure reading.** `No route to host` with `ip neigh` showing `FAILED` for the
guest address means the domain is not running or the network is down, not that
SSH is misconfigured:

| Symptom | Meaning | Fix |
|---|---|---|
| `vm-state` says `shut-off` | the domain is off | `make vm-start` |
| `vm-state` says `running`, still no route | the network is inactive | `make vm-state` reports `network (default)`; `sudo virsh net-start default` |
| `running` and network active, no lease | the guest is still booting or DHCP failed | `virsh -c qemu:///system console lab-k0s` |

Do not `virsh destroy` a running domain to "fix" this: it is a hard power cut.
Force-start only applies when the domain is shut off, and `make vm-start` is that.

## Step 7: run the k0s track inside the guest

**Objective.** Continue with the cluster and the four environment namespaces.

**Do it.** From this repository inside the guest, follow
[Phase 4](phase-4-k0s-cluster-environments.md): `make k0s-cluster-preflight`,
`make k0s-cluster-install-tools`, `make k0s-cluster-up`, `make k0s-cluster-check`,
`make k0s-envs-build`, `make k0s-envs-deploy`, `make k0s-envs-check`.

**Verify it worked.** Phase 4 states the exact success line for each step. The
guest reports `cgroup2fs` because Ubuntu 24.04 uses unified cgroups by default.

## Step 8: remove the VM

**Objective.** Return the workstation to its previous state.

**Do it.** `VM_ASSUME_YES=yes make vm-destroy`.

**Verify it worked.** `removed lab-k0s`; `make vm-state` reports
`vm (lab-k0s): absent`. It destroys the domain and removes its storage, and
touches nothing else.

## If something fails

- `Permission denied` from virsh: the session lacks the `libvirt` group. Logging out and
  back in fixes it, but you do not have to: run the command through the group instead, which
  applies to that one command in the current terminal.

  ```bash
  sg libvirt -c 'bash scripts/vm-provision.sh state'
  sg libvirt -c 'virsh -c qemu:///system list --all'
  ```

  `sg` re-runs the command with `libvirt` as the effective group, so it needs no new login.
  Two limits worth knowing: it only helps if the account is **already** a member (`id -nG`
  lists it), and it needs permission to change groups. A shell that cannot change groups
  answers `setgroups: Operation not permitted`, and then the only way is a real login session
  — which is also why an agent or sandboxed shell may be unable to read libvirt state at all
  while the operator's terminal can.
- A VM already named `lab-k0s`: `make vm-destroy` first; create refuses to
  redefine an existing domain.
- `no guest lease`: cloud-init is still running, or the network is inactive.
  Check `virsh -c qemu:///system net-info default` and the console.
- `stage needs non-interactive sudo`: run `sudo -v` in that terminal and retry.

## Recorded evidence

- `bash scripts/test-vm-provision.sh` prints `20 vm provision cases passed`. The
  suite stubs `virsh`, `virt-install`, `qemu-img`, `systemctl`, `sudo` and `cp`,
  so it needs no libvirt, no VM, and no root. It caught two real defects while it
  was written: `detect_cloud_image` returned success without printing the path,
  which produced a `cp --` with an empty source; a test stub had an unrealistic
  `domifaddr` layout; and the first live run showed `preflight` failing on the
  cloud-init file it was itself supposed to generate, making the documented step
  order impossible.
- Runner parity: 9 mise tasks, 9 Make recipes, 9 Just recipes.
- `shellcheck -S warning -x -P scripts`: clean on both new scripts.
- The first live creation succeeded on 2026-12-11 on `qq-l230` (Linux Mint 22.3):
  `virt-install --import` printed `created lab-k0s` and the guest came up at
  `192.168.122.81`. The full transcript, the failing attempt, and the guest state
  are recorded in
  [`vm-virt/00-INSTALL-qemu_virt-07--live-create-evidence.md`](../vm-virt/00-INSTALL-qemu_virt-07--live-create-evidence.md).
- Guest state after cloud-init: Ubuntu 24.04.5 LTS, `cgroup2fs`, `sudo -n` ok,
  `cloud-init status: done`, `podman` present, 7.8 GiB RAM, 35.7 GiB free on
  `/var/lib`. Every `k0s-cluster-preflight` threshold is satisfied.
- **Autostart is not yet proven.** `make vm-autostart` was run and the guest was
  then rebooted with `sudo reboot` inside it; the guest came back. A guest reboot
  cannot exercise autostart, because autostart only acts when the *host* boots and
  libvirt starts the domain. Proving it needs a host reboot with no manual step.
  The first failure in this sequence, SSH answering `No route to host` after a
  guest reboot, motivated the start and autostart actions but does not explain
  itself: nothing was captured about the domain state at that moment, because the
  shell running these notes had no access to the libvirt socket.
- The k0s cluster came back by itself inside that guest, with no manual step:
  `k0scontroller` `active`/`enabled`, API probing, both ports listening, node
  `Ready`, and the four environment namespaces `Active`. `mise run k0s:envs:check`
  passed in all four with 2/2 Ready pods. That evidence lives in the
  [Phase 4 runbook](phase-4-k0s-cluster-environments.md).

## Autostart verified after a host reboot (2026-12-17)

The claim "the VM starts when the host boots" was asserted but never observed. It is now
observed, with the host rebooted and nothing started by hand:

| Check | Result |
| --- | --- |
| `bash scripts/vm-provision.sh autostart` | `autostart enabled for lab-k0s; it starts when the host boots` |
| `bash scripts/vm-provision.sh state` | `vm (lab-k0s): running`, `guest ip: 192.168.122.81` |
| guest `uptime` | `up 3:08`, matching the reboot: the guest came up with the host, not after a manual start |
| `kubectl get nodes` in the guest | `lab-k0s  Ready  control-plane  v1.37.3+k0s` |
| `k0s:storage:check` | passed in all four environments |
| `k0s:world-data:check` | marker visible only in `/exports/world/dev` |
| `k0s:rwx-proof` | a file written by one replica read by another |
| `k0s:rustfs:check` | enforcement held for dev, test, qa and prod |
| `https://lab-k0s.<tailnet>.ts.net` from the workstation | `403` with `ssl_verify_result=0`; a signed list with the supervisor key `200` |

That last row is the one worth keeping: Tailscale Serve is configured with `--bg`, so it is part
of the node's persistent state and came back by itself, including the certificate for the name.
Nothing in this stack needs a human after a reboot, which is exactly what the earlier phase
promised and could not prove.
