# kind and k0s boot recovery on host reboot

Feature: a documented, runner-exposed way to verify both lab clusters after a host
reboot and, when the operator opts in, to restore them automatically with a rootless
Podman user unit plus linger.
Branch: `pending-work-dec-2026`.

## Specs

S1. "how to review after host reboot to ensure kind cluster gets active"
S2. "can i add a systemd service to ensure start on reboot?"
S3. "Podman rootless (unidad de usuario + linger)" — the supported runtime for the autostart path.
S4. "Cluster kind Y cluster k0s" — the service must cover both clusters, and must not start a
    k0s cluster that the operator removed on purpose.
S5. "Implementar los scripts + runners + runbook" — implementation in `scripts/`, exposed through
    Make, Just and mise, with a read-only explanation script and a runbook.

## Tasks

- [x] T1 (S1, S2, S4) Recovery library and read-only post-reboot check:
      `scripts/boot-recovery-common.sh`, `scripts/boot-recovery.sh {state|check}`.
      Route: inline. Evidence: L5, commit 71024b5.
- [x] T2 (S2, S3, S4) User unit management: `scripts/boot-recovery.sh {enable|disable|run-unit}`,
      unit that starts only what is enabled, `linger` reported and enabled by `enable`.
      Route: inline. Evidence: L5, commit 71024b5.
- [x] T3 (S4, S5) Explanation script, mise tasks, Make and Just recipes, help text.
      Route: inline. Evidence: L5, commit 71024b5.
- [x] T4 (S1, S2, S4) Stubbed tests: `scripts/test-boot-recovery.sh`.
      Route: inline. Evidence: L5, commit 71024b5.
- [x] T5 (S5) Runbook `docs/phase-5-boot-recovery.md` plus README link.
      Route: inline. Evidence: L6, this commit.
- [ ] T6 (S1) Live post-reboot run on a host with Podman and sudo.
      Blocked outside this sandbox; run `make boot-check` after a real reboot and record it here.

## Log

L1. (user, verbatim)
    "explain from the repo docs and scripts how to :
    - set up kind cluster and dev/test/qa environments
    - how to review after host reboot to ensure kind cluster gets active
    - can i add a systemd service to ensure start on reboot?
    - detail the steps, mention the scripts/make/just/mise tasks for the step"

L2. (decision) Answers to the scoping questions: rootless Podman with a user unit and linger;
    the unit covers both kind and k0s; implement scripts, runners and runbook.

L3. (decision) The unit reads `boot-recovery.env` and starts only the clusters the operator
    enabled, so a deliberate `kind:down` or `k0s:cluster:down` is never undone at the next boot.

L4. (evidence) `docs/phase-0-kind-lab.md` and `docs/kind-profile-rebuild.md` give the post-reboot
    read-only checks; nothing in the repository manages a systemd unit for kind or linger.

L5. (evidence, T1-T4) `bash scripts/test-boot-recovery.sh` -> "21 boot recovery
    cases passed", repeated 5 times with the same result. The suite stubs podman,
    kind, kubectl, loginctl, systemctl and sudo, so it proves routing and branch
    decisions without a runtime, systemd, or cluster. `bash -n` passes on the four
    new scripts; `mise/tasks/boot.toml` parses as TOML with 7 tasks.
    Two real defects found and fixed: `enable` wrote a relative `Environment=PATH`
    (cwd `.`) when kind came from PATH, and `boot_verdict` fell through to `pass`
    when a single unreadable k0s fact was the reason it was not `fail`.

L6. (evidence, T5) `docs/phase-5-boot-recovery.md` exists and every relative
    link in it resolves; `README.md` links it after the test-kind-lab line.

L7. (known, pre-existing, not this feature) `bash scripts/test-kind-lab.sh`
    fails on this host because the tracked `env` sets `CLUSTER_NAME=em-tst-001`
    while the suite expects the documented `em-tst-00`. `env`,
    `scripts/kind-lab.sh`, and `scripts/test-kind-lab.sh` are untouched here.

L8. (open) T6 live post-reboot proof.
