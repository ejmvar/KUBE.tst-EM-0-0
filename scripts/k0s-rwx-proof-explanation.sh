#!/usr/bin/env bash
set -euo pipefail

# Read-only explanation of the ReadWriteMany proof. It runs no cluster command.
cat <<'EXPLANATION'
Objective
  Show that two replicas of one environment share /env-data: a file written through
  one pod is readable, unchanged, through another. This is the property that makes
  the claim ReadWriteMany instead of ReadWriteOnce, and the reason local-path was
  replaced for this volume.

Steps, in order

  1. Resolve the environment namespace and require a reachable cluster.
     Signal of success: no error about the cluster; the run continues.
     Signal of failure: "the k0s API is not reachable" or "kubectl is not on PATH".

  2. List the replicas of the app in that namespace and pick two.
     Signal of success: two pod names, the first treated as writer, the second as
     reader.
     Signal of failure: "need two running replicas in <namespace> to prove sharing".
     One replica cannot prove sharing, only that the volume exists.

  3. Write a unique token through the writer pod into /env-data/rwx-proof.
     Signal of success: the run continues; the token includes the UTC time and the
     writer pod name, so a stale file cannot pass as a fresh write.
     Signal of failure: "could not write through <pod>".

  4. Read the same path through the reader pod.
     Signal of success: the exact token comes back.
     Signal of failure: empty output means the replicas are not sharing the volume;
     a different value means they see different bytes. Either way the run stops with
     a message that says which.

  5. Remove the proof file unless --keep was passed.
     Signal of success: "removed /env-data/rwx-proof from <namespace>".
     With --keep: "kept /env-data/rwx-proof in <namespace>".

Successful ending
  "RWX proof passed: a file written by <writer> was read by <reader>."

Why the token carries the pod name
  If both replicas saw their own private directory, each would still be able to read
  a file it wrote itself. Reading a file the OTHER pod wrote with a value that names
  that pod is what rules that out.
EXPLANATION
