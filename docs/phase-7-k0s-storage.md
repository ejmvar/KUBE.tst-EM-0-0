# Phase 7: persistent storage at /global-data

**Goal:** give every environment namespace real storage, mounted at
`/global-data` in the `joke-app` pods, and prove the app reads and writes it.

Prerequisite: a running [Phase 4 k0s cluster](phase-4-k0s-cluster-environments.md)
with the four environments deployed.

## Why a provisioner and not a hostPath

A `hostPath` volume shares the node's filesystem with the container and bypasses
the API's claim model: no capacity request, no binding, no lifecycle. A
StorageClass with a real provisioner makes the claim meaningful, so "storage is
provided" is something to observe rather than assume.

The lab uses [local-path-provisioner](https://github.com/rancher/local-path-provisioner)
pinned to `v0.0.30`. Its manifest is fetched at install time from a pinned URL and
**verified by SHA256** (`fe682186b00400fe7e2b72bae16f63e47a56a6dcc677938c6642139ef670045e`),
the same pattern the k0s binary install uses. A mismatch aborts before anything is
applied.

## Isolation choice

`k0s/base/storage.yaml` declares one claim named `global-data`, and the overlays
place it in each environment namespace, so **each environment gets its own
volume**. That keeps the isolation the constitution asks for instead of sharing
one directory across `dev`, `test`, `qa`, and `prod`.

If you want one volume shared by all four, that is a different design: it needs a
`ReadWriteMany` capable provisioner (NFS, CephFS) because `local-path` is
`ReadWriteOnce`.

## Runner map

| Action | mise | Make | Just |
| --- | --- | --- | --- |
| Report everything | `mise run k0s:storage:state` | `make k0s-storage-state` | `just k0s-storage-state` |
| Install the provisioner | `mise run k0s:storage:install` | `make k0s-storage-install` | `just k0s-storage-install` |
| Verify storage | `mise run k0s:storage:check` | `make k0s-storage-check` | `just k0s-storage-check` |
| Remove the provisioner | `mise run k0s:storage:teardown` | `make k0s-storage-teardown` | `just k0s-storage-teardown` |
| Test without a cluster | `mise run k0s:storage:test` | `make k0s-storage-test` | `just k0s-storage-test` |

## Step 1: record the state before

**Do it.** `make k0s-storage-state`

**Verify it worked.** Before installing, expect `storage class: local-path,
default=no`, `provisioner pod: absent`, and one line per environment showing
`global-data: absent`.

## Step 2: install the provisioner

**Do it.** `make k0s-storage-install`

**Verify it worked.** `Fetching ...`, `Checksum verified: fe682186...`,
`Marked local-path as the default storage class`, `Provisioner is Running`.
A checksum mismatch stops with `checksum mismatch` and applies nothing.

## Step 3: redeploy so the claims bind

**Do it.** `make k0s-envs-build` then `make k0s-envs-deploy`

**Verify it worked.** `kubectl get pvc -A` shows `global-data` **Bound** in each
environment. `local-path` uses `WaitForFirstConsumer`, so a claim stays `Pending`
until a pod uses it; that is why the deploy comes after the install.

## Step 4: prove the app reads and writes it

**Do it.** `make k0s-storage-check`

**Verify it worked.** Per environment: `global-data: Bound` and
`app reads and writes /global-data`, ending in
`Storage check passed: one Bound claim per environment, read and write proven.`

The app exposes `/storage`, which prints `df -h /global-data` **and** a
write-then-read proof. The proof is the part that matters: `df` alone would look
healthy even if the volume were not mounted, because it would describe the
container filesystem.

Ask for it directly:

```bash
bash scripts/k0s-envs.sh request dev /storage
```

## Step 5: prove the data is persistent, not local

**Do it.** Write a marker through the app, delete the pod, and read it back:

```bash
bash scripts/k0s-envs.sh request dev /storage          # writes access-check
kubectl --kubeconfig .k0s/admin.conf -n em-dev delete pod -l app=joke-app
kubectl --kubeconfig .k0s/admin.conf -n em-dev wait --for=condition=Ready pod -l app=joke-app --timeout=120s
bash scripts/k0s-envs.sh request dev /storage
```

**Verify it worked.** The second read shows the file with the timestamp of the
**first** write, not a fresh one. That is what proves persistence: a container
filesystem would lose it.

## Step 6: remove the provisioner

**Do it.** `K0S_STORAGE_ASSUME_YES=yes make k0s-storage-teardown`

**Verify it worked.** `Removed StorageClass local-path and namespace
local-path-storage`, and `Claims and their data stay`. Deleting the provisioner
does not delete data; removing the namespaces does.

## If something fails

| Symptom | Cause | Fix |
|---|---|---|
| claim stays `Pending` | `WaitForFirstConsumer` and no pod uses it yet | `make k0s-envs-deploy` |
| `provisioner: absent` | the class was installed but the pod is not scheduled | `kubectl -n local-path-storage get pods` |
| `df` shows the container root | the volume is not mounted | check `volumeMounts` in `k0s/base/backend.yaml` |
| `write+read: failed` | the volume is read-only or missing | read the error in the endpoint output |
| mount fails on deploy | the claim is in the wrong namespace | overlays set the namespace; do not hardcode one |

## Recorded evidence

- `bash scripts/test-k0s-storage.sh` prints `11 k0s storage cases passed`. It
  stubs `kubectl` and `curl`, and it asserts the checksum guard, that `state` is
  read-only, that `check` fails on an unbound claim or an unproven write, and that
  `teardown` refuses without `K0S_STORAGE_ASSUME_YES`.
Live run on the guest cluster, 2026-12-14:

| Step | Result |
|---|---|
| `make k0s-storage-install` | manifest fetched and checksum verified; class `local-path` created and marked default; `Provisioner is Running` |
| `make k0s-storage-state` | `storage class: local-path, default=true`, provisioner `Running` |
| `make k0s-envs-deploy` | `Deployed dev, test, qa, prod with 2 pods each.` |
| claims | `global-data` **Bound** in `em-dev`, `em-test`, `em-qa`, `em-prod`, 1Gi RWO |
| `make k0s-storage-check` | `Storage check passed: one Bound claim per environment, read and write proven.` with `app reads and writes /global-data` per environment |
| persistence | marker read `joke-app-b54976b65-k85kh 2026-12-14T12:14:35Z`; both `em-dev` pods deleted and the new pods came up as `bknd4` and `h452t`; the marker still read `k85kh 2026-12-14T12:14:35Z` |

The persistence row is the one that matters: the marker kept the **old pod's
hostname and timestamp**, so the file lived in the claim, not in a container.

Three defects the live run exposed that the stubs could not:

- `podman save` refuses an existing archive, so a second build of any version failed
  after the first one wrote the bundle. The bundle is now removed before saving.
- `state` printed `default=` with an empty value for a missing class while this
  runbook promised `default=no`.
- `require_cluster` reported "The k0s API is not reachable" when the real cause was
  `kubectl` missing from `PATH`, which sends a reader after the wrong problem.
