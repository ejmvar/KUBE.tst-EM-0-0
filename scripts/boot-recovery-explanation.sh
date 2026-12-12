#!/usr/bin/env bash
cat <<'TEXT'
Objective: after a host reboot, know whether the lab clusters are actually active,
and optionally have a rootless Podman user unit restore the ones you enabled.

Part A: review after a reboot, without changing anything.

1. Confirm the container runtime started for your account.
   Command: make boot-state / just boot-state / mise run boot:state
   Success: runtime: rootless-podman.
   Failure: runtime: missing or podman-rootful. Rootless Podman needs the user
   session; without linger no user session exists at boot, so check linger next.

2. Confirm the kind cluster survived.
   Same command reports kind cluster (<CLUSTER_NAME>): present or absent, and
   kind API (kind-<CLUSTER_NAME>): reachable, unreachable, or unknown.
   Success: present and reachable.
   Failure: absent means the runtime started but the nodes did not come back;
   run kind-up. unreachable means the nodes exist but the API is not serving;
   inspect the control-plane container before deleting anything.

3. Confirm the host-level k0s service, if you use that track.
   Same command reports k0s service: installed or absent and k0s API: reachable.
   unknown means this shell has no non-interactive sudo; run the check in an
   interactive terminal after sudo -v.

4. Get one verdict.
   Command: make boot-check / just boot-check / mise run boot:check
   Success: boot verdict: pass and exit 0.
   Skip: boot verdict: skip and exit 0 when the only unreadable fact is the
   host-level k0s service. Record it as unproven, not as a pass.
   Failure: boot verdict: fail and exit 1; the lines above name what is wrong.

Part B: opt in to automatic restore at boot.

5. Enable the unit.
   Command: make boot-autostart-enable / mise run boot:autostart:enable
   Add K0S_ENABLED=yes in front of it to cover the k0s cluster too.
   It writes ~/.local/state/em-lab/boot-recovery.env, writes the user unit
   ~/.config/systemd/user/em-lab-autostart.service, enables linger, then
   enables and starts the unit.
   Success: "Autostart enabled" plus linger: enabled.
   Failure: the runtime is not rootless Podman, or linger stays off; the
   message names which. Nothing is written outside those two directories.

6. Verify the unit body without rebooting.
   Command: make boot-autostart-run / mise run boot:autostart:run
   Success: "=== boot recovery finished" and the selected clusters reachable.
   Failure: "=== boot recovery failed" and the log path; read that log.

7. Reboot and repeat Part A. A pass after a real reboot is the only proof that
   autostart works; steps 5 and 6 do not prove the boot ordering.

8. Turn it off.
   Command: make boot-autostart-disable / mise run boot:autostart:disable
   It disables and removes the unit. Clusters and linger are left as they are.
   To stop a cluster coming back, also remove it: kind-down or k0s-cluster-down.

Why a user unit and not a system unit: rootless Podman stores its containers and
images in the user's namespace. A system unit would run as root and see none of
them. Linger is what lets the user manager start at boot without a login.

Make and Just expose the same actions with hyphens in place of colons:
boot-state, boot-check, boot-autostart-enable, boot-autostart-disable,
boot-autostart-run, boot-autostart-explanation.
TEXT
