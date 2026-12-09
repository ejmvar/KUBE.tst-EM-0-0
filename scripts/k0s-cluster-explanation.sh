#!/usr/bin/env bash
cat <<'TEXT'
Objective: take a host with no cluster to one single-node k0s cluster and back,
with pinned tools, a verified download, and a checked lifecycle.

0. Record the start: mise run k0s:cluster:state (read-only, no sudo prompt)
   Success: prints the host, a missing binary or version, and "cluster API: unreachable".
   Failure: none; this step only reports.
1. Verify the host: mise run k0s:cluster:preflight
   Checks: systemd, cgroup v2, sudo, 4 GiB RAM, 10 GiB on /var/lib, free 6443/9443,
   podman/docker for the app image, kubectl, and k0s sysinfo when the binary exists.
   Success: ends with "preflight passed".
   Failure: names the failed check; fix it before creating a service.
2. Install the pinned tools: mise run k0s:cluster:install-tools
   Downloads k0s v1.37.3+k0s.0 for amd64 or arm64 into .k0s/bin, verifies the pinned
   SHA256, then validates k0s/k0s.yaml with "k0s config validate".
   Success: prints the installed version and "Config valid".
   Failure: checksum mismatch or download error; no binary is installed.
3. Create the cluster: mise run k0s:cluster:up
   Copies k0s/k0s.yaml to /etc/k0s/k0s.yaml, runs
   "k0s install controller --enable-worker --no-taints --start", copies the admin
   kubeconfig to .k0s/admin.conf, and waits for a Ready node without taints.
   Success: "k0s cluster is up: <node>".
   Failure: refuses when k0s is already installed; otherwise inspect sudo journalctl -u k0scontroller.
4. Check it: mise run k0s:cluster:check (read-only)
   Verifies k0s status, node Ready, no taints, /etc/k0s/k0s.yaml equal to the repo config,
   and every kube-system pod Ready.
   Success: "k0s cluster check passed".
   Failure: reports the tainted node, config drift, or the pods that are not Ready.
5. Remove it: mise run k0s:cluster:down
   Runs k0s stop, k0s reset, removes .k0s/admin.conf, and confirms the service is gone.
   Success: "k0s reset complete"; reboot before reinstalling on the same host.
   Failure: after reset k0s still reports an installation; inspect the service files.
6. Prove the lifecycle on a clean host: mise run k0s:cluster:smoke
   Refuses an existing installation, then runs up, check, and down, and removes what
   it created if a step fails.
7. Prove the whole path from zero: mise run k0s:verify
   Refuses an existing installation, then runs state, preflight, install-tools, up,
   the environment build/deploy/check/teardown, down, and state again. Four
   namespaces (em-dev, em-test, em-qa, em-prod) run two pods each in the middle of the run.

Make and Just expose the same actions with hyphens: k0s-cluster-state,
k0s-cluster-preflight, k0s-cluster-install-tools, k0s-cluster-up,
k0s-cluster-check, k0s-cluster-down, k0s-cluster-smoke, k0s-verify.
TEXT