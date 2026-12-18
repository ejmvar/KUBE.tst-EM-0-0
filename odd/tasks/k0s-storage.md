# Persistent storage at /global-data

Feature: add a StorageClass, a claim per environment mounted at `/global-data`, and
an app endpoint that proves read and write access.
Branch: `feat/k0s-storage`, based on `origin/main`.

## Specs

S1. "add StorageClass and add real storage, also test it is provided and accessed"
S2. "modify the JOKE app to obtain df from a storage accessible as /global-data/"

## Tasks

- [x] T1 (S1) Pin the provisioner manifest by version and SHA256.
      Route: inline. Evidence: L2.
- [x] T2 (S1, S2) `k0s/base/storage.yaml`, kustomization entry, `/global-data`
      volumeMount, image bump to 0.1.2. Route: inline.
- [x] T3 (S2) `/storage` endpoint: `df` plus a write-then-read proof.
      Route: inline.
- [x] T4 (S1) `scripts/k0s-storage.sh` with `state`, `install`, `check`,
      `teardown`; `request` action added to `k0s-envs.sh`. Route: inline.
- [x] T5 (S1) `scripts/test-k0s-storage.sh`, 11 stubbed cases. Route: inline.
      Evidence: L3.
- [x] T6 (S1) Runners, runbook `docs/phase-7-k0s-storage.md`. Route: inline.
- [x] T7 (S1) Live run: provisioner Running, four claims Bound, endpoint proves
      access, data survives a pod restart. Route: the user's guest. Evidence: L5.

## Log

L1. (user, verbatim)
    "3: add StorageClass and add real storage, also test it is provided and accessed:
    modify the JOKE app to obtain df from a storage accessible as /global-data/"

L2. (decision) `local-path-provisioner` v0.0.30, manifest fetched at install time
    from a pinned URL and verified by SHA256
    `fe682186b00400fe7e2b72bae16f63e47a56a6dcc677938c6642139ef670045e`, mirroring
    the k0s binary install. Vendoring the 161-line manifest was the alternative;
    fetching with a checksum keeps the repository small and fails loudly on drift.

L3. (evidence) `bash scripts/test-k0s-storage.sh` -> "11 k0s storage cases passed".
    The suite caught three defects in itself before it passed: a wildcard written
    inside quotes so it matched literally, a stray brace in the stubbed payload, and
    a missing kubeconfig that `k0s-envs.sh request` requires.

L4. (decision) One claim per environment rather than one shared volume. The
    constitution asks for isolation between environments, and `local-path` is
    `ReadWriteOnce`; sharing would need NFS or CephFS.

L5. (evidence, live, 2026-12-14) Install verified the checksum and marked the class
    default; the provisioner reached Running. Deploy rolled out the four
    environments and all four `global-data` claims came up Bound (1Gi RWO,
    local-path, WaitForFirstConsumer). `k0s:storage:check` passed in all four with
    "app reads and writes /global-data". Persistence: the marker read
    `joke-app-b54976b65-k85kh 2026-12-14T12:14:35Z`, both em-dev pods were deleted,
    new pods came up as bknd4 and h452t, and the marker still read the old hostname
    and timestamp, so the file lived in the claim and not in a container.

L6. (defects found only on the live run) `podman save` refuses an existing archive,
    so a rebuilt version failed after the first bundle was written; `state` printed
    `default=` empty where the runbook promised `default=no`; and `require_cluster`
    blamed the API when `kubectl` was simply missing from PATH. All three are fixed
    and covered by a case.
