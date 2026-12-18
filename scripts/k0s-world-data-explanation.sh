#!/usr/bin/env bash
set -euo pipefail

# Read-only explanation of the world-data workflow. It runs no cluster command.
cat <<'EXPLANATION'
Objective
  Give dev, test and qa one shared writable volume at /world-data, all backed by the
  same NFS export, while keeping each environment unable to name another's directory.
  Production never mounts it.

The shape, and why
  One PersistentVolume per environment, all with the same server and a different
  spec.nfs.path (/world/dev, /world/test, /world/qa). The server address is written
  once in k0s/world-data/assets.yaml as a placeholder and filled in by the install
  action from the live ClusterIP, so it is never copied into three overlays.

  Isolation comes from the path, not from fsGroup: fsGroup is a kubelet mechanism for
  local and CSI volumes and is ignored on NFS. A design that relied on it would
  enforce nothing.

Steps, in order

  1. Read the NFS server address from its Service.
     Signal of success: an address is found and the run continues.
     Signal of failure: "no nfs-server Service in nfs-storage; run
     k0s:storage:install-nfs first".

  2. Create /exports/world/<env> for each usable environment on the server.
     Signal of success: "created /exports/world/dev /exports/world/test
     /exports/world/qa on the NFS server".
     Signal of failure: "could not create ... on the NFS server".

  3. Fill the address into the manifest and apply it.
     Signal of success: "applied world-data volumes and claims for dev test qa".
     Signal of failure: "the manifest still carries the address placeholder after
     substitution", which means the substitution silently matched nothing.

  4. Wait for every claim to bind, then say what to do next.
     Signal of success: "every world-data claim is Bound" and
     "make k0s-envs-deploy".
     Signal of failure: the state lines, then "not every world-data claim reached
     Bound".

check, and what makes it evidence
  It confirms each volume and claim is Bound, writes a marker through a dev pod, and
  then looks for that marker in the server's dev directory and in the other
  environments' directories. Present in dev and absent elsewhere is the isolation
  claim, observed. "dev's marker is visible in qa" means the layout is not isolated,
  whatever the manifests say.

Successful ending
  "world-data check passed: one volume per environment, isolated by path."
EXPLANATION
