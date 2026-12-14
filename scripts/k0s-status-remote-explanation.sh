#!/usr/bin/env bash
cat <<'EOT'
Objective: read the current state of the k0s lab cluster from the workstation,
over SSH, without changing anything.

Why a script and not `make` over ssh: the Makefile recipes call `mise run ...`, and
an SSH command runs a non-interactive shell that never reads the login profile. The
PATH there is /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin, so
`mise` is not found and every target fails with "mise: No such file or directory".
This script exports $HOME/.local/bin itself.

1. Find the guest address.
   Command: make vm-ip
   Success: one IPv4 address on stdout.

2. Read everything.
   Command: VM_HOST=<address> make k0s-status-remote
   Sections: host, k0s, node, namespaces, workloads, services, endpoints, storage,
   events. A failing API query exits non-zero; the rest degrades per section.
   Failure: "mise is not installed for this account" (install it in the guest),
   "no kubeconfig" (run k0s:cluster:up), or an ssh connection error.

3. Read one section.
   Command: VM_HOST=<address> make k0s-status-remote SECTION=node
   Use it when you only care about one answer.

4. Read what is not obvious from a `get`.
   The workloads section prints, per lab pod, its restart count and the reason of
   the last termination. That is how the two restarts per pod were explained: every
   pod, plus kube-proxy, kube-router and metrics-server, restarted at the same
   instant with reason `Unknown`, which is the runtime restarting at boot, not a
   crash loop. The count has stayed put since.

The script sends read commands only; the test asserts that no apply, delete,
create, patch, scale, exec or rollout ever leaves it.
EOT
