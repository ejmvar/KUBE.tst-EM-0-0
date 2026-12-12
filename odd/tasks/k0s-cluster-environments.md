# k0s cluster and dev/test/qa/prod environments

Feature: a documented, runner-exposed k0s workflow that goes from zero clusters to
one single-node k0s cluster carrying four environment namespaces (`em-dev`, `em-test`,
`em-qa`, `em-prod`), each running exactly two application pods, and back to zero.
Branch: `pending-work-dec-2026`. No commit yet; the worktree holds unrelated uncommitted files.

## Specs

S1. "prepare same documentation for setting up the cluster with k0s"
S2. "then setting up dev, test, qa, prod with 2 pods"
S3. "verify starting from no clusters"
S4. "put detailed instructions step by step: the objective of the step, any pre-requisite and verifications, the code in scripts/make/just/mise for verification of prerequisites, the instructions for the step, how to verify the step worked (by hand, with scripts, make/mise/just tasks for verification)"

## Tasks

- [x] T1 (S1) Manifests: `k0s/k0s.yaml`, `k0s/base/*`, `k0s/overlays/{dev,test,qa,prod}/*`. Route: inline.
      Evidence: `kubectl kustomize` renders 2 replicas in em-dev/em-test/em-qa/em-prod; L7.
- [x] T2 (S1, S3) Cluster workflow: `scripts/k0s-common.sh`, `scripts/k0s-cluster.sh`. Route: inline.
      Evidence: L6, L7.
- [x] T3 (S2) Environment workflow: `scripts/k0s-envs.sh`. Route: inline. Evidence: L7.
- [x] T4 (S1, S2, S4) Runner parity and explanations: `scripts/k0s-cluster-explanation.sh`,
      `scripts/k0s-envs-explanation.sh`, `mise/tasks/k0s.toml`, `Makefile`, `justfile`.
      Evidence: L7.
- [x] T5 (S3) Tests: `scripts/test-k0s-cluster.sh` (22 cases), `scripts/test-k0s-envs.sh` (13 cases).
      Route: inline plus one delegated writer for the envs test. Evidence: L7.
- [x] T6 (S4) Runbook: `docs/phase-4-k0s-cluster-environments.md` plus README link.
      Route: delegated writer, reviewed inline. Evidence: L8.
- [x] T7 (S3) Live run on a host with sudo and a working container runtime.
      Route: the user ran it on the lab-k0s guest. Evidence: L9.

## Log

L1. (user, verbatim)
    "prepare same documentation for setting up the cluster with k0s, then setting up dev, test, qa, prod with 2 pods.
    verify starting from no clusters
    put detailed instructions  step by step: the objective of the step, any pre-requisite and verifications, the code in scripts/make/just/mise for verification of prerequisites,  the instructions for the step,  how to verify the step worked (by hand, with scripts, make/mise/just tasks for verification)"

L2. (decision) k0s release pinned to `v1.37.3+k0s.0` (GitHub `releases/latest` on 2026-12-08),
    matching kubectl stable `v1.37.3`. SHA256 from the release `sha256sums.txt`:
    amd64 `1104c14987757196b9b7966714aa10bed9a6608cdb5b7f8313d5a9ae709c6840`,
    arm64 `81468a97d4a1d6c86840bcbe90f0af07f4c4b5b6b7bff530cca78ba882a26ec7`.

L3. (decision) Topology: one host, `k0s install controller --enable-worker --no-taints`
    so the single node also runs workloads and the cluster stays expandable (CONSTITUTION).
    Namespaces follow the user's words (`em-dev`, `em-test`, `em-qa`, `em-prod`);
    CONSTITUTION tokens are `demo/tst/stg/qa/prd`, so `test` and `prod` are the requested
    working names and `dev` is not a CONSTITUTION environment. Documented in the runbook.

L4. (evidence) Existing repo tests at start: `scripts/test-doc-workflows.sh` passes;
    `scripts/test-kind-lab.sh` fails because `env` sets `CLUSTER_NAME=em-tst-001` while the
    test asserts `em-tst-00` (pre-existing, unrelated, left untouched);
    `scripts/test-kind-phase3.sh` needs a real `kubectl` that this host does not have.

L5. (evidence) Agent sandbox: `sudo` denied ("no new privileges"), container runtimes crash
    on any container start, so no live k0s cluster can be created here. Live steps T7 remain
    for the host owner; everything else is verified with hermetic routing/static tests,
    a real checksum-verified tool download, `k0s config validate`, and `kubectl kustomize`.
L6. (correction to L4) `scripts/test-doc-workflows.sh` fails at the time of writing because it
    runs `scripts/kind-phase0.sh smoke`, which runs `scripts/test-kind-lab.sh`, which fails on the
    committed `CLUSTER_NAME=em-tst-001` drift. The k0s work does not touch it.

L7. (evidence) Verified in this sandbox on 2026-12-08:
    - `kubectl v1.37.3 kustomize k0s/overlays/{dev,test,qa,prod}` renders `em-<env>` with
      `replicas: 2` and `localhost/joke-app:0.1.1`.
    - `.k0s/bin/k0s` (v1.37.3+k0s.0, amd64) downloaded from the release asset with the pinned
      SHA256 `1104c149...c6840` verified by `sha256sum -c`.
    - `.k0s/bin/k0s config validate --config k0s/k0s.yaml` exits 0.
    - `bash scripts/test-k0s-cluster.sh` -> `22 k0s cluster cases passed`.
    - `bash scripts/test-k0s-envs.sh` -> `13 k0s envs cases passed`.
    - `make help`, `just --list` (just 1.59.0), and `mise tasks` (mise 2026.12.5) list the same
      15 k0s actions; `make -n` and `just --dry-run` resolve to the mise tasks.
    - `bash scripts/k0s-cluster.sh state` reports the binary and `cluster API: unreachable`.
    - `bash scripts/k0s-cluster.sh preflight` stops at
      `preflight failed: sudo is required to install the k0s service and import images`,
      the sandbox limitation from L5.

L8. (evidence) The runbook was reviewed line by line against the scripts: 163 quoted strings
    extracted, and every message without a placeholder exists verbatim in `scripts/*.sh`.
    Two invented absolute paths in Step 2 were corrected to `<repository>/...`.

L9. (open) Live cluster, environment, and teardown steps are not executed (T7). The runbook
    states this in its "Recorded evidence" section instead of claiming a live run.
L9. (evidence, live) First live run on 2026-12-12 in the libvirt guest
    `lab-k0s` (Ubuntu 24.04.5 LTS, cgroup2fs, 7.8 GiB RAM, podman). install-tools
    succeeded; up failed with `connection refused` on localhost:6443 while
    `k0s status` reported `Kube-api probing successful: true` and 6443/9443 were
    listening. Root cause: the kubeconfig is written before the control plane binds
    its port, and the script queried the API once, immediately. Fixed by
    `wait_api` (`K0S_API_WAIT`, default 120s) plus a journalctl hint on timeout.
    Two cases added: up survives a cold API, up fails with the hint when the API
    never answers. Suite: 24 cases. The four environment namespaces and the reboot
    check are still to be recorded.

L10. (evidence, live, 2026-12-12) After `sudo reboot` inside the guest, with no
    manual step afterwards: k0scontroller active and enabled with
    a fresh PID, `Kube-api probing successful: true`, 6443/9443 listening, node
    lab-k0s Ready (control-plane), namespaces em-dev/em-test/em-qa/em-prod Active.
    `mise run k0s:envs:check` passed for all four: 2/2 pods Ready, 2 endpoints,
    cluster DNS answered 'Ok'. This closes the reboot gap T7 left open.
    Observation: the check prints `v1 Endpoints is deprecated in v1.33+`; the
    EndpointSlice migration is a follow-up, and the check still passes.

L11. (correction, user) The reboots in this log were guest reboots, not host
    reboots: "el reboot fue en el guest". An earlier version of L10 said the host
    had rebooted; that was wrong and is corrected here. The proof offered then was
    `uptime -p` reporting three minutes, read inside the guest, so it described the
    guest and said nothing about the host.
