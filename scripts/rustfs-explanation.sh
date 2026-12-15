#!/usr/bin/env bash
set -euo pipefail

# Read-only explanation of the RustFS workflow. It runs no cluster command.
cat <<'EXPLANATION'
Objective
  One S3-compatible object store in the cluster for logs and metrics, with credentials
  that make "an environment can write but cannot read its neighbours" a property of the
  server instead of a convention in application code.

Why object storage and not the shared directory
  /world-data is a filesystem: whoever can mount it has the same rights as everybody
  else. A key, by contrast, can be created with only s3:PutObject on one bucket prefix.
  That is the difference between a rule the code respects and a rule the storage
  enforces.

Steps of install, in order

  1. Read the NFS server address.
     Signal of success: an address is found.
     Signal of failure: "no nfs-server Service in nfs-storage; run
     k0s:storage:install-nfs first".

  2. Prepare /exports/rustfs on the server, owned by 10001:10001.
     Signal of success: "prepared /exports/rustfs owned by 10001:10001".
     Signal of failure: "could not prepare /exports/rustfs for uid 10001".
     The owner matters: the container runs as 10001, and fsGroup is ignored on NFS, so a
     root-owned directory makes the pod fail on write with a permission error rather
     than a message about ownership.

  3. Generate the root credentials if they do not exist.
     Signal of success: "generated root credentials in secret rustfs-root", or
     "root credentials already exist; left unchanged" on a second run.
     They are generated, never committed: the image otherwise accepts the published
     rustfsadmin:rustfsadmin pair.

  4. Apply the pinned manifest, with the server address substituted.
     Signal of success: "applied RustFS in rustfs".
     Signal of failure: "the manifest still carries the address placeholder after
     substitution", which means the substitution silently matched nothing.

  5. Wait for the pod.
     Signal of success: "RustFS pod is Ready" and the two endpoints.
     Signal of failure: the pods, then the pod's last events, then "RustFS did not become
     Ready within <n>s".

What check proves
  The pod is Running, and the S3 API answers 403 to an anonymous request. 403 is the
  useful answer: it means the store is listening AND refusing. A 200 would mean it is
  open, and no answer means nothing is listening.

Successful ending
  "RustFS check passed."
EXPLANATION
