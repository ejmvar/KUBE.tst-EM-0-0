# Phase 4: k0s cluster and environment namespaces

**Goal:** create, check, and remove one single-node k0s cluster on one Linux host, with four environment namespaces and two `joke-app` pods in each.
The existing kind phases remain valid; this is a separate k0s track. It has no gateway, database, storage, TLS, or high availability (HA).

## What you need

| Requirement | Notes |
| --- | --- |
| Linux host with `sudo` and systemd | The workflow installs and resets a host-level k0s service. `sudo` must remain authenticated for non-interactive commands. |
| cgroup v2 | Required by the host preflight. |
| 4 GiB RAM | Minimum checked by preflight. |
| 10 GiB free on `/var/lib` | Minimum checked by preflight. |
| Ports 6443 and 9443 free | The k0s API ports checked by preflight. |
| Podman or Docker | Podman is the default image engine; set `K0S_IMAGE_ENGINE=docker` to use Docker. |
| `mise` and `kubectl` | `kubectl` is provided by the repository's mise tool configuration. Install it with `mise install`. |
| k0s `v1.37.3+k0s.0` | The script pins the version and verifies the published SHA256 before installing. amd64: `1104c14987757196b9b7966714aa10bed9a6608cdb5b7f8313d5a9ae709c6840`; arm64: `81468a97d4a1d6c86840bcbe90f0af07f4c4b5b6b7bff530cca78ba882a26ec7`. |

## Environments

| Namespace | Workload | Cluster |
| --- | --- | --- |
| `em-dev` | 2 `joke-app` pods (`localhost/joke-app:0.1.1`, `imagePullPolicy: Never`) | One shared single-node cluster |
| `em-test` | 2 `joke-app` pods (`localhost/joke-app:0.1.1`, `imagePullPolicy: Never`) | One shared single-node cluster |
| `em-qa` | 2 `joke-app` pods (`localhost/joke-app:0.1.1`, `imagePullPolicy: Never`) | One shared single-node cluster |
| `em-prod` | 2 `joke-app` pods (`localhost/joke-app:0.1.1`, `imagePullPolicy: Never`) | One shared single-node cluster |

CONSTITUTION's canonical environment tokens are `demo/tst/stg/qa/prd`. These four namespace names follow the operator's requested words: `test` and `prod` map to `tst` and `prd`, and `dev` is not a CONSTITUTION environment. Renaming an environment means renaming its overlay directory under `k0s/overlays/` as well.

## Runner map

Each Make and Just recipe uses hyphens where the mise task uses colons.

| Action | mise | Make | Just |
| --- | --- | --- | --- |
| Explain cluster workflow | `mise run k0s:cluster:explanation` | `make k0s-cluster-explanation` | `just k0s-cluster-explanation` |
| Report cluster state | `mise run k0s:cluster:state` | `make k0s-cluster-state` | `just k0s-cluster-state` |
| Host preflight | `mise run k0s:cluster:preflight` | `make k0s-cluster-preflight` | `just k0s-cluster-preflight` |
| Install pinned tools | `mise run k0s:cluster:install-tools` | `make k0s-cluster-install-tools` | `just k0s-cluster-install-tools` |
| Create cluster | `mise run k0s:cluster:up` | `make k0s-cluster-up` | `just k0s-cluster-up` |
| Check cluster | `mise run k0s:cluster:check` | `make k0s-cluster-check` | `just k0s-cluster-check` |
| Remove cluster | `mise run k0s:cluster:down` | `make k0s-cluster-down` | `just k0s-cluster-down` |
| Cluster lifecycle smoke test | `mise run k0s:cluster:smoke` | `make k0s-cluster-smoke` | `just k0s-cluster-smoke` |
| Prove complete from-zero path | `mise run k0s:verify` | `make k0s-verify` | `just k0s-verify` |
| Explain environments workflow | `mise run k0s:envs:explanation` | `make k0s-envs-explanation` | `just k0s-envs-explanation` |
| Build and import image | `mise run k0s:envs:build` | `make k0s-envs-build` | `just k0s-envs-build` |
| Deploy environments | `mise run k0s:envs:deploy` | `make k0s-envs-deploy` | `just k0s-envs-deploy` |
| Check environments | `mise run k0s:envs:check` | `make k0s-envs-check` | `just k0s-envs-check` |
| Remove environments | `mise run k0s:envs:teardown` | `make k0s-envs-teardown` | `just k0s-envs-teardown` |
| Run non-cluster tests | `mise run k0s:test` | `make k0s-test` | `just k0s-test` |

The [cluster explanation script](../scripts/k0s-cluster-explanation.sh) and [environment explanation script](../scripts/k0s-envs-explanation.sh) give the ordered actions and their expected signals without running the workflow.

## See the current state from the workstation

`make k0s-cluster-state` and `k0s-cluster-check` must run **inside** the guest. Over
SSH they fail with `mise: No such file or directory`, because an SSH command runs a
non-interactive shell that never reads the login profile, so `$HOME/.local/bin` is
not on `PATH` and the Makefile recipes cannot find `mise`.

Use the read-only helper instead:

```bash
make vm-ip                                     # the guest address
VM_HOST=<address> make k0s-status-remote       # every section
VM_HOST=<address> make k0s-status-remote SECTION=node
```

Sections: `host`, `k0s`, `node`, `namespaces`, `workloads`, `services`,
`endpoints`, `storage`, `events`. It sends read commands only, and the test asserts
that no write command ever leaves it.

The `workloads` section prints each lab pod's restart count and the reason of its
last termination, which is how pod restarts get explained instead of guessed.

## Step 0: Record the zero state

**Objective.** Record the host and confirm there is no k0s cluster or workflow kubeconfig before starting. This check is read-only and does not create `.k0s/`.

**Prerequisite and how to verify it.** Start from a host where no cluster is intended to be running. Run `make k0s-cluster-state`, then `bash scripts/k0s-cluster.sh state` to record the same state directly.

**Do it.** Run `mise run k0s:cluster:state`. By hand, check `sudo k0s status` (if a `k0s` command is already installed on the host), `kubectl config get-contexts`, and `test ! -e .k0s`. A clean start has no installed k0s service, no contexts listed, and no `.k0s/` directory.

**Verify it worked.** By hand, the status command must fail because no k0s installation is present; `kubectl config get-contexts` should list no contexts; `test ! -e .k0s` should succeed. The script is `bash scripts/k0s-cluster.sh state`; runners are `make k0s-cluster-state`, `just k0s-cluster-state`, and `mise run k0s:cluster:state`. The expected state line is `cluster API: unreachable` and the kubeconfig line reports it missing. If the service or API is present, stop and identify the cluster owner before continuing; do not reset an unknown cluster.

## Step 1: Run the host preflight

**Objective.** Check that the host can run the single-node cluster and build/import its application image before installing anything.

**Prerequisite and how to verify it.** Confirm Step 0's zero state with `make k0s-cluster-state` and `bash scripts/k0s-cluster.sh state`. Have an interactive terminal available so `sudo` can authenticate.

**Do it.** Install missing host packages by hand. Ensure systemd is running, cgroup v2 is enabled, at least 4 GiB RAM and 10 GiB free on `/var/lib` are available, ports 6443 and 9443 are free, and `curl`, `tar`, `sha256sum`, `kubectl`, `sudo`, and the chosen Podman or Docker engine are on `PATH`. Run `mise install` for the repository's kubectl tool, authenticate with `sudo -v`, then run `make k0s-cluster-preflight` or `mise run k0s:cluster:preflight`.

**Verify it worked.** By hand, inspect `uname -r`, `stat -fc %T /sys/fs/cgroup`, `df -Pk /var/lib`, and `ss -Htln`; the cgroup type should be `cgroup2fs` and the required ports should be free. Run `bash scripts/k0s-cluster.sh preflight`; the Make and Just checks are `make k0s-cluster-preflight` and `just k0s-cluster-preflight`, and the mise task is `mise run k0s:cluster:preflight`. The exact success line is `preflight passed: this host can host the single-node k0s lab.` If a check fails, install/fix that host prerequisite and rerun preflight; if `ss` is unavailable, the script reports that the port check was skipped, so verify the ports by another host-approved method before proceeding.

## Step 2: Install the pinned tools

**Objective.** Install the pinned k0s binary after its SHA256 is verified, then validate the repository cluster configuration and inspect k0s host-system checks.

**Prerequisite and how to verify it.** Complete Step 1: run `make k0s-cluster-preflight` and `bash scripts/k0s-cluster.sh preflight`. Confirm the output says the host preflight passed and `mise install` provided kubectl.

**Do it.** Run `mise run k0s:cluster:install-tools` or `make k0s-cluster-install-tools`. The script downloads the binary to `.k0s/bin/k0s`, verifies the pinned architecture checksum, then runs `k0s config validate --config k0s/k0s.yaml` and `k0s sysinfo`.

**Verify it worked.** By hand, run `.k0s/bin/k0s version` and `.k0s/bin/k0s config validate --config k0s/k0s.yaml`. Run `bash scripts/k0s-cluster.sh install-tools`; the runners are `make k0s-cluster-install-tools`, `just k0s-cluster-install-tools`, and `mise run k0s:cluster:install-tools`. On a fresh install, expect `Installed <repository>/.k0s/bin/k0s (v1.37.3+k0s.0) after a verified checksum.` and `Config valid: <repository>/k0s/k0s.yaml`; if already installed, the script reports `k0s v1.37.3+k0s.0 already present at <repository>/.k0s/bin/k0s (remove it to force a new download)`. If the download or checksum check fails, do not use an unverified binary; check access to the release asset and rerun the command.

## Step 3: Create the cluster

**Objective.** Install the repository configuration and start one controller that also accepts workloads on its single node.

**Prerequisite and how to verify it.** Confirm the pinned binary and config validation from Step 2 with `make k0s-cluster-state` and `bash scripts/k0s-cluster.sh state`; the report should show k0s `v1.37.3+k0s.0` and no installed service. Re-run `make k0s-cluster-preflight` and `bash scripts/k0s-cluster.sh preflight` if the host conditions have changed.

**Do it.** Run `make k0s-cluster-up` or `mise run k0s:cluster:up`. The script copies `k0s/k0s.yaml` to `/etc/k0s/k0s.yaml`, runs `k0s install controller --enable-worker --no-taints --config /etc/k0s/k0s.yaml --start`, copies `/var/lib/k0s/pki/admin.conf` to `.k0s/admin.conf`, and waits for a Ready node with no taints.

**Verify it worked.** By hand, run `kubectl --kubeconfig .k0s/admin.conf cluster-info` and `kubectl --kubeconfig .k0s/admin.conf get nodes -o wide`; the node must be Ready, and `kubectl --kubeconfig .k0s/admin.conf get nodes -o jsonpath='{.items[*].spec.taints[*].key}'` should print no taint keys. Run `bash scripts/k0s-cluster.sh up`; runners are `make k0s-cluster-up`, `just k0s-cluster-up`, and `mise run k0s:cluster:up`. The exact success line is `k0s cluster is up: <node>` with the actual node name in place of `<node>`. If the script reports an existing installation, use Step 4 to check it rather than creating another; if bootstrap times out, inspect `sudo journalctl -u k0scontroller`.

## Step 4: Check the cluster

**Objective.** Check k0s status, node readiness and taints, installed-config equality, and readiness of every kube-system pod without changing the cluster.

**Prerequisite and how to verify it.** Complete Step 3 and confirm it with `make k0s-cluster-state` and `bash scripts/k0s-cluster.sh state`; the API should be reachable.

**Do it.** Run `make k0s-cluster-check` or `mise run k0s:cluster:check`.

**Verify it worked.** By hand, run `sudo .k0s/bin/k0s status`, `kubectl --kubeconfig .k0s/admin.conf get nodes -o wide`, `kubectl --kubeconfig .k0s/admin.conf get nodes -o jsonpath='{.items[*].spec.taints[*].key}'`, `sudo cmp -s k0s/k0s.yaml /etc/k0s/k0s.yaml`, and `kubectl --kubeconfig .k0s/admin.conf -n kube-system get pods`; all kube-system pods must be Ready and the taint output empty. Run `bash scripts/k0s-cluster.sh check`; runners are `make k0s-cluster-check`, `just k0s-cluster-check`, and `mise run k0s:cluster:check`. The exact success line is `k0s cluster check passed: node <node> Ready on Kubernetes <version> with <count> kube-system pods Ready and no node taints.` If the node is tainted, or the installed config differs, follow the script's error and correction instructions; if a system pod is not Ready, inspect that pod before deploying.

## Step 5: Build and import the application image

**Objective.** Build `localhost/joke-app:0.1.1` if it is absent from the selected image engine, then import it into the k0s containerd so `imagePullPolicy: Never` can use it.

**Prerequisite and how to verify it.** The cluster must pass `make k0s-cluster-check` and `bash scripts/k0s-cluster.sh check`. Confirm the selected image engine is installed by checking `podman --version` or `docker --version`.

**Do it.** Run `make k0s-envs-build` or `mise run k0s:envs:build`. With Podman, the script builds from `backend/src/backend`, saves with `podman save --format docker-archive -o .k0s/images/joke-app.tar localhost/joke-app:0.1.1`, and runs `sudo .k0s/bin/k0s ctr images import .k0s/images/joke-app.tar`. With Docker, it uses `docker save -o` for the archive and imports it with the same k0s command.

**Verify it worked.** By hand, run `sudo .k0s/bin/k0s ctr images ls -q` and confirm `localhost/joke-app:0.1.1` is listed. Run `bash scripts/k0s-envs.sh build`; runners are `make k0s-envs-build`, `just k0s-envs-build`, and `mise run k0s:envs:build`. The exact success line is `Image imported into the k0s containerd: localhost/joke-app:0.1.1`. If a deployment later reports `ErrImageNeverPull`, this import did not run successfully or targeted a different engine/container store; repeat the build/import with the engine configured for this workflow.

## Step 6: Deploy the four environments

**Objective.** Create and label each managed environment namespace, apply its overlay, and wait for two `joke-app` replicas to roll out.

**Prerequisite and how to verify it.** The cluster must pass `make k0s-cluster-check` and `bash scripts/k0s-cluster.sh check`; Step 5 must show the image in k0s containerd using `make k0s-envs-build` and `bash scripts/k0s-envs.sh build`.

**Do it.** Run `make k0s-envs-deploy` or `mise run k0s:envs:deploy`. For each environment, the script creates the namespace and labels it `k0s.kubernetes-lab.io/managed=<env>` when it is absent, applies `kubectl apply -k k0s/overlays/<env>`, and waits for `deployment/joke-app` rollout.

**Verify it worked.** By hand, run `kubectl --kubeconfig .k0s/admin.conf get namespaces`, then in each namespace run `kubectl --kubeconfig .k0s/admin.conf -n em-dev get deployment joke-app`, `kubectl --kubeconfig .k0s/admin.conf -n em-dev get pods`, and `kubectl --kubeconfig .k0s/admin.conf -n em-dev get service joke-app` (substitute each of `em-test`, `em-qa`, and `em-prod` for `em-dev`). Run `bash scripts/k0s-envs.sh deploy`; runners are `make k0s-envs-deploy`, `just k0s-envs-deploy`, and `mise run k0s:envs:deploy`. The exact final success line is `Deployed dev, test, qa, prod with 2 pods each.` and there is one `Rolled out em-<environment>` line for each namespace. If rollout does not finish, inspect `kubectl --kubeconfig .k0s/admin.conf -n <namespace> get pods -o wide` and the pod events; a missing image points back to Step 5, while a tainted or unready node points back to Step 4.

## Step 7: Verify pods and cluster DNS

**Objective.** Verify two desired and Ready replicas, two Service endpoints, and successful `/health` and `/health/hostname` responses through cluster DNS in each namespace.

**Prerequisite and how to verify it.** Complete Step 6 and run `make k0s-cluster-check` with `bash scripts/k0s-cluster.sh check`, then `make k0s-envs-deploy` with `bash scripts/k0s-envs.sh deploy` to confirm the deployment.

**Do it.** Run `make k0s-envs-check` or `mise run k0s:envs:check`. The check waits for rollout, confirms desired and ready replicas and Ready pods, checks Service endpoints, requests `/health` expecting `Ok`, and confirms `/health/hostname` names a pod in the same namespace.

**Verify it worked.** By hand, inspect `kubectl --kubeconfig .k0s/admin.conf -n em-dev get deployment joke-app`, `kubectl --kubeconfig .k0s/admin.conf -n em-dev get pods`, and `kubectl --kubeconfig .k0s/admin.conf -n em-dev get endpoints joke-app`; test DNS with `kubectl --kubeconfig .k0s/admin.conf -n em-dev exec deployment/joke-app -- python -c "import urllib.request; print(urllib.request.urlopen('http://joke-app.em-dev.svc.cluster.local/health', timeout=5).read().decode().strip())"` and repeat for `/health/hostname` and the other namespaces. Run `bash scripts/k0s-envs.sh check`; runners are `make k0s-envs-check`, `just k0s-envs-check`, and `mise run k0s:envs:check`. The exact success lines are `em-<environment> check passed: 2/2 pods Ready, 2 endpoints, and cluster DNS answered 'Ok'.` for each environment and `Environment check passed: dev, test, qa, prod each run 2 pods.` If a replica or endpoint count is wrong, inspect the deployment and pods in that namespace; if DNS or health fails, inspect the `joke-app` Service and the returned hostname before continuing.

## Step 8: Remove the environments

**Objective.** Delete only the four namespaces that carry this workflow's managed label, leaving the cluster running.

**Prerequisite and how to verify it.** Confirm the cluster is reachable with `make k0s-cluster-state` and `bash scripts/k0s-cluster.sh state`. Run `make k0s-envs-check` and `bash scripts/k0s-envs.sh check` to record the environment state before removal.

**Do it.** Run `make k0s-envs-teardown` or `mise run k0s:envs:teardown`. The script refuses to delete a namespace that is not marked as managed for its environment.

**Verify it worked.** By hand, run `kubectl --kubeconfig .k0s/admin.conf get namespaces` and confirm `em-dev`, `em-test`, `em-qa`, and `em-prod` are absent. Run `bash scripts/k0s-envs.sh teardown`; runners are `make k0s-envs-teardown`, `just k0s-envs-teardown`, and `mise run k0s:envs:teardown`. The exact success line is `Teardown passed: only the managed environment namespaces were removed.` If a namespace is not managed by the workflow, the script refuses to delete it; confirm its ownership before deciding what to do with it.

## Step 9: Remove the cluster

**Objective.** Stop and reset k0s, remove the workflow kubeconfig, and return the host to a no-cluster state.

**Prerequisite and how to verify it.** Remove the environment namespaces first using Step 8. Confirm the current service and API state with `make k0s-cluster-state` and `bash scripts/k0s-cluster.sh state`.

**Do it.** Run `make k0s-cluster-down` or `mise run k0s:cluster:down`. The script runs `sudo .k0s/bin/k0s stop`, `sudo .k0s/bin/k0s reset`, and removes `.k0s/admin.conf`. k0s recommends rebooting before reinstalling on this host to clear leftover network state.

**Verify it worked.** By hand, run `sudo .k0s/bin/k0s status` and confirm it no longer reports an installation; confirm `test ! -e .k0s/admin.conf` succeeds. Run `bash scripts/k0s-cluster.sh down`; runners are `make k0s-cluster-down`, `just k0s-cluster-down`, and `mise run k0s:cluster:down`. The exact success lines are `k0s reset complete; the local kubeconfig was removed.` and `k0s recommends a reboot before reinstalling on this host to clear leftover network state.` If reset still reports an installation or leaves network state, follow the script's diagnostic and reboot before trying another installation.

## Step 10: Prove the complete path from zero

**Objective.** Run the whole workflow from zero through cluster creation, image import, deployment and checks of all four environments, teardown, and return to zero.

**Prerequisite and how to verify it.** Begin from Step 0. Run `make k0s-cluster-state` and `bash scripts/k0s-cluster.sh state`; there must be no installed cluster and no reachable API. Complete host preparation from Step 1 before starting.

**Do it.** Run `make k0s-verify` (also available as `just k0s-verify` or `mise run k0s:verify`). The script refuses to run if k0s is installed or a cluster is reachable with `.k0s/admin.conf`; it then runs state, preflight, tool installation, cluster creation, image build/import, environment deploy/check/teardown, cluster removal, and a final state check.

**Verify it worked.** By hand, after completion, `sudo .k0s/bin/k0s status` must not report an installed service, `test ! -e .k0s/admin.conf` must succeed, and `kubectl --kubeconfig .k0s/admin.conf cluster-info` must not reach a cluster. Run `bash scripts/k0s-cluster.sh verify`; the runners are `make k0s-verify`, `just k0s-verify`, and `mise run k0s:verify`. The exact success line is `From-zero verification passed: one k0s cluster, dev, test, qa, prod each with 2 pods, then a clean teardown.` If it refuses to start, first confirm that the cluster is one you are authorized to remove; if a run fails, the script attempts to remove the environments and cluster created by that run, then inspect its reported failure before retrying.

## Recorded evidence (2026-12-08)

- `kubectl kustomize` with kubectl `v1.37.3` rendered the four overlays; `em-dev`, `em-test`, `em-qa`, and `em-prod` each have `replicas: 2`.
- `k0s v1.37.3+k0s.0 config validate --config k0s/k0s.yaml` exited 0.
- The pinned amd64 download's SHA256 was verified against `1104c14987757196b9b7966714aa10bed9a6608cdb5b7f8313d5a9ae709c6840`.
- `bash scripts/test-k0s-cluster.sh` passes 22 cases and `bash scripts/test-k0s-envs.sh` passes 13 cases. Run both with `mise run k0s:test`.

The live cluster, environment, and teardown steps were first executed on
2026-12-12 on a libvirt guest (`lab-k0s`, Ubuntu 24.04.5 LTS, cgroup v2, 7.8 GiB
RAM) created with the [lab VM runbook](phase-6-lab-vm.md).

What the first live run proved and what it broke:

- `k0s:cluster:install-tools` worked: `k0s v1.37.3+k0s.0 already present`, config
  valid, client `v1.37.1`. `k0s sysinfo` reported four `unknown` conntrack warnings
  (IPv4/IPv6 NAT and conntrack), which are warnings, not failures.
- `k0s:cluster:up` **failed** with `connection refused` on `localhost:6443`. The
  controller was healthy: `k0s status` reported `Kube-api probing successful: true`
  and ports 6443 and 9443 were listening a few seconds later. The script wrote the
  kubeconfig as soon as the file existed and queried the API in the same breath, so
  a healthy cluster read as a broken one. Fixed by waiting for the API to answer
  (`K0S_API_WAIT`, default 120s) before the first query, with
  `sudo journalctl -u k0scontroller` named on timeout.
- After the fix the same host reports a Ready node with no taints.

The environment and reboot checks were recorded on 2026-12-12 on the same guest,
after `sudo reboot` **inside the guest**:

- `mise run k0s:envs:deploy` created `em-dev`, `em-test`, `em-qa`, and `em-prod`,
  each running two pods.
- `mise run k0s:envs:check` passed in all four:
  `em-<environment> check passed: 2/2 pods Ready, 2 endpoints, and cluster DNS
  answered 'Ok'.` and `Environment check passed: dev, test, qa, prod each run
  2 pods.`
- After that guest reboot, with no manual step: `systemctl` reports
  `k0scontroller` `active` and `enabled` with a fresh PID, `k0s status` reports
  `Kube-api probing successful: true`, ports 6443 and 9443 listen, the node is
  `Ready`, the four namespaces are `Active`, and the same environment check passes
  with 2/2 Ready pods per namespace. This is the k0s system unit restarting itself
  inside a booting guest; it says nothing about the host, and nothing about libvirt
  autostart.

Known warning, not a failure: the environment check prints `Warning: v1 Endpoints
is deprecated in v1.33+; use discovery.k8s.io/v1 EndpointSlice`. The check still
reads `/health` and `/health/hostname` through cluster DNS and passes; migrating
the endpoints lookup is a follow-up, not part of this record.

## If something fails

- `ErrImageNeverPull` means the image import did not run successfully or targeted the wrong engine/container store. Repeat Step 5 and confirm the image appears in k0s containerd.
- A node taint means `--no-taints` did not take effect. Check the `k0s install controller` invocation and rerun the cluster checks.
- A port-in-use error means one of the required ports is occupied. Stop the other service or change `K0S_API_PORT` as the preflight message directs, then rerun preflight.
- If sudo is unavailable non-interactively, authenticate in an interactive terminal with `sudo -v` and rerun preflight.
- If `k0s reset` leaves state, reboot before reinstalling; k0s recommends rebooting to clear leftover network state.
- If a namespace is not managed by the workflow, the scripts refuse to touch it. Delete it by hand only after confirming its ownership.

## Not in scope

This track does not install a Gateway API implementation or gateway, database, storage, secrets, multi-node/HA setup, or public TLS. See [Phase 2 DNS and access options](phase-2-dns-options.md) for the existing DNS-options discussion.
