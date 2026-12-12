# Phase 5: review the lab after a host reboot, and restore it on purpose

**Goal:** after a reboot, know in one command whether the kind lab and the k0s
cluster are actually active, and opt in to a rootless Podman user unit that
restores only the clusters you enabled. This phase changes no cluster manifest
and installs no system unit.

Prerequisite: a working [Phase 0 kind lab](phase-0-kind-lab.md) and, if you use
that track, a running [Phase 4 k0s cluster](phase-4-k0s-cluster-environments.md).

## Runner map

Each Make and Just recipe uses hyphens where the mise task uses colons.

| Action | mise | Make | Just |
| --- | --- | --- | --- |
| Explain (read-only) | `mise run boot:explanation` | `make boot-autostart-explanation` | `just boot-autostart-explanation` |
| Report everything | `mise run boot:state` | `make boot-state` | `just boot-state` |
| Post-reboot verdict | `mise run boot:check` | `make boot-check` | `just boot-check` |
| Enable autostart | `mise run boot:autostart:enable` | `make boot-autostart-enable` | `just boot-autostart-enable` |
| Disable autostart | `mise run boot:autostart:disable` | `make boot-autostart-disable` | `just boot-autostart-disable` |
| Run the unit body now | `mise run boot:autostart:run` | `make boot-autostart-run` | `just boot-autostart-run` |
| Test without a cluster | `mise run boot:test` | `make boot-test` | `just boot-test` |

The [explanation script](../scripts/boot-recovery-explanation.sh) gives the same
order with the success and failure signals.

## Why rootless Podman needs linger

Rootless Podman keeps its containers and images inside the user's own namespace.
At boot, systemd only starts a user session when someone logs in, unless linger
is enabled. So the failure chain after a reboot is: no linger, no user session,
no `podman`, no kind nodes, and a `kubectl` that cannot reach the API. Nothing is
wrong with the cluster; the runtime was never there.

A **system** unit cannot fix that: it runs as root and cannot see the user's
containers. That is why the unit below is a **user** unit. Docker would need a
system unit and is out of scope here; `enable` refuses the Docker provider rather
than writing a unit that cannot work.

## Step 1: check the zero state before the reboot

**Objective.** Record what runs now, so the post-reboot report has a baseline.

**Do it.** Run `make boot-state` (or `mise run boot:state`).

**Verify it worked.** The report names the host, the repository, the provider,
the kind cluster name, the runtime, linger, the unit path, the unit file, the
unit's enabled state, both autostart settings, the kind cluster and API state,
and the k0s binary, service, and API state. On a first run, expect
`unit file: absent`, `kind autostart: disabled`, `k0s autostart: disabled`.
This command is read-only.

## Step 2: reboot and run the post-reboot verdict

**Objective.** Decide whether the lab came back, without changing anything.

**Do it.** Reboot the host, log in, then run `make boot-check` (or
`mise run boot:check`).

**Verify it worked.** The report ends in exactly one of three lines:

| Line | Exit | Meaning |
| --- | --- | --- |
| `boot verdict: pass` | 0 | Every check held. |
| `boot verdict: skip` | 0 | One fact was unreadable: the host-level k0s service, because this shell has no non-interactive `sudo`. **This is not a pass.** Rerun in an interactive terminal after `sudo -v`. |
| `boot verdict: fail` | 1 | A `hint:` line on stderr names what to fix. |

The reported fields are `runtime`, `linger`, `autostart unit`, `kind cluster
(<CLUSTER_NAME>)`, `kind API (kind-<CLUSTER_NAME>)`, `k0s service`, and
`k0s API`. Read them in this order:

1. `runtime: rootless-podman` is required for the autostart path. `missing` or
   `podman-rootful` means the runtime did not start for this account.
2. `kind cluster: present` with `kind API: unreachable` means the nodes exist but
   the control plane does not serve. Inspect the control-plane container before
   deleting anything; `make kind-down` throws the cluster away.
3. `k0s service: no-binary` means this host never installed k0s, which is not a
   failure. `installed` with `k0s API: unreachable` points at
   `sudo journalctl -u k0scontroller`.

The commands behind each field are the ones in the [Phase 0 runbook](phase-0-kind-lab.md)
and the [Phase 4 runbook](phase-4-k0s-cluster-environments.md):
`podman info --format 'rootless={{.Host.Security.Rootless}} cgroups={{.Host.CgroupsVersion}}'`,
`kind get clusters`, `kubectl --context kind-<CLUSTER_NAME> --request-timeout=10s cluster-info`,
`sudo .k0s/bin/k0s status`, and `kubectl --kubeconfig .k0s/admin.conf cluster-info`.

## Step 3: enable autostart on purpose

**Objective.** Write the user unit and turn on linger, for rootless Podman only.

**Do it.** Run `make boot-autostart-enable`. To cover the k0s cluster too, pass
the setting in the same environment: `K0S_ENABLED=yes make boot-autostart-enable`.
A `K0S_ENABLED=yes` already recorded in `boot-recovery.env` is preserved when the
variable is absent.

**Verify it worked.** Expect, in order, `Enabled clusters: kind=yes k0s=<yes|no>`,
`Wrote ~/.config/systemd/user/em-lab-autostart.service`, `Enabled linger for
<user>` (only when linger was off), and `Autostart enabled`. Confirm by hand:

```bash
systemctl --user cat em-lab-autostart.service
systemctl --user is-enabled em-lab-autostart.service
loginctl show-user "$USER" -p Linger
cat ~/.local/state/em-lab/boot-recovery.env
```

**Side effects.** It writes exactly two places: `~/.local/state/em-lab/`
(`boot-recovery.env`, `autostart.log`) and `~/.config/systemd/user/`. It also
runs `loginctl enable-linger` and `systemctl --user enable --now`. If linger
cannot be enabled, it stops before enabling the unit and exits 1: a unit that
cannot run at boot must not look enabled.

## Step 4: prove the unit body without rebooting

**Objective.** Run what boot will run, now, and read its log.

**Do it.** `make boot-autostart-run` (or `mise run boot:autostart:run`).

**Verify it worked.** Expect a `--- <cluster>: up` / `--- <cluster>: check` block
for each enabled cluster, `--- <cluster>: not enabled for autostart` for the
others, and `=== boot recovery finished`. A failure ends with
`=== boot recovery failed` and names the log at
`~/.local/state/em-lab/autostart.log`.

The unit starts **only** what `boot-recovery.env` says is enabled. A deliberate
`make kind-down` or `make k0s-cluster-down` therefore stays removed at the next
boot; nothing resurrects a cluster you removed. `run-unit` also refuses to
install anything: when k0s is enabled but its host service is not installed, it
fails and tells you to run `make k0s-cluster-up`.

## Step 5: reboot again for the real proof

**Objective.** Only a pass after a real reboot proves the boot ordering.

**Do it.** Reboot and repeat Step 2.

**Verify it worked.** `boot verdict: pass`, with `autostart unit: enabled`,
`linger: enabled`, and the enabled clusters `present` and `reachable`. Steps 3
and 4 do not prove this: they run inside an existing session.

## Step 6: turn autostart off

**Objective.** Return to manual control.

**Do it.** `make boot-autostart-disable`.

**Verify it worked.** `Autostart disabled`, the unit file is gone from
`~/.config/systemd/user/`, and `make boot-state` reports `unit enabled: disabled`.
Disable leaves the clusters and linger exactly as they are; to stop a cluster
coming back, remove the cluster as well (`make kind-down`, `make k0s-cluster-down`).

## If something fails

- `runtime: missing` after a reboot: linger is off or the provider is wrong. Run
  `loginctl show-user "$USER" -p Linger`; enable autostart to turn it on.
- `pool`/cgroup delegation errors while creating the cluster: rerun the creation
  inside a delegated scope, `systemd-run --user --scope -p Delegate=yes mise run kind:up`,
  as the [Phase 0 runbook](phase-0-kind-lab.md) describes.
- `enable` refuses with `needs rootless Podman` or `podman-rootful`: fix the
  runtime first; a system unit is not a workaround for a rootless lab.
- `boot verdict: skip` twice in a row: the k0s service is the only unknown, and
  `sudo -v` in that same terminal is required to name it.
- Any test failure: run `make boot-test`; it needs no runtime, no systemd, and
  no cluster, so a failure there is a script defect, not a host problem.

## Not in scope

No system unit, no Docker autostart, no Mac or OrbStack path, and no automatic
deployment of application workloads at boot. Phase 1, 3, and 4 workloads keep
their existing deploy and check tasks.

## Recorded evidence (2026-12-09)

- `bash scripts/test-boot-recovery.sh` prints `21 boot recovery cases passed`
  (repeated 5 times, same result). The suite stubs `podman`, `kind`, `kubectl`,
  `loginctl`, `systemctl`, and `sudo`, so it proves routing and decision
  branches without touching a real runtime.
- `bash -n` passes on all four new scripts; `mise/tasks/boot.toml` parses as TOML
  with 7 tasks; `make help` lists the seven `boot-*` recipes.
- Defects found and fixed during that verification: `enable` wrote a relative
  `Environment=PATH` when `kind` came from `PATH`, and `boot_verdict` could report
  `pass` when a single unreadable k0s fact was the only reason it was not `fail`.
- The live post-reboot run (Step 5) is **NOT** recorded yet. It needs a real host
  reboot with rootless Podman and `sudo`; record it here with the host OS, the
  tool versions, and the `make boot-check` output.
- Known pre-existing, unrelated: `bash scripts/test-kind-lab.sh` fails on a host
  whose `env` sets `CLUSTER_NAME=em-tst-001` while the suite expects `em-tst-00`.
  That file is untouched by this phase.
