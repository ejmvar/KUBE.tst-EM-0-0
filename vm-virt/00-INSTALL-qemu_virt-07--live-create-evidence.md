# Recorded evidence: the first successful live creation

Host: `qq-l230`, Linux Mint 22.3, x86_64, 24 threads, 31 GiB RAM.
Guest: `lab-k0s`, Ubuntu 24.04.5 LTS. Date: 2026-12-11.

## What the failing attempt looked like

```
sg libvirt -c virt-install --name lab-k0s --memory 8192 --vcpus 4 ...
WARNING  VIRTINSTALL_OSINFO_DISABLE_REQUIRE set. Skipping fatal error.
Using default --name vm1
ERROR
--memory amount in MiB is required
--disk storage must be specified
An install method must be specified
```

Two independent causes:

1. `sg -c` takes a single command string. Without quotes, `virt-install` ran with
   no arguments at all and every flag was consumed by `sg`. Hence `vm1`.
2. Earlier, `--location <cloud image>` failed with
   `Could not find an installable distribution at URL ...`: that flag expects an
   install tree, and a cloud image is a finished disk.

## What the working run printed

```
Starting install...
Allocating 'virtinst-rsu36st4-cloudinit.iso'
Transferring 'virtinst-rsu36st4-cloudinit.iso'
Creating domain...
Domain creation completed.
created lab-k0s
192.168.122.81
```

`virt-install` built its own cloud-init seed ISO, which is why the name
`virtinst-...-cloudinit.iso` appears; nothing was configured by hand.

## Guest state after cloud-init finished

Read over SSH with a throwaway known_hosts file, so nothing was written to the
working machine:

| Check | Result |
|---|---|
| `hostname` | `lab-k0s` |
| `id -un` | `qq` |
| `/etc/os-release` | `Ubuntu 24.04.5 LTS` |
| `stat -fc %T /sys/fs/cgroup` | `cgroup2fs` |
| `sudo -n true` | ok (passwordless, as the k0s preflight requires) |
| `cloud-init status` | `done` |
| `command -v podman` | `/usr/bin/podman` |
| memory | 7.8 GiB |
| free on `/var/lib` | 35.7 GiB |

Every threshold in `make k0s-cluster-preflight` is satisfied: 4 GiB RAM, 10 GiB
free on `/var/lib`, cgroup v2, systemd, `sudo -n`, and an image engine.

## What is still not proven

The k0s cluster itself has not run yet. Creating the guest proves the VM, not the
cluster. The next step is the Phase 4 runbook inside the guest.
