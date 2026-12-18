# Phase 7: persistent storage at /env-data and /local-data

**Goal:** give every environment namespace durable shared storage at `/env-data`
and ephemeral scratch space at `/local-data`, and prove the app reads and writes
the durable one.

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

`k0s/base/storage.yaml` declares one claim named `env-data`, and the overlays
place it in each environment namespace, so **each environment gets its own
volume**. That keeps the isolation the constitution asks for instead of sharing
one directory across `dev`, `test`, `qa`, and `prod`.

`k0s/base/backend.yaml` mounts two volumes, and the difference between them is
the point:

| Path | Volume | Lifetime | Shared |
| --- | --- | --- | --- |
| `/env-data` | `PersistentVolumeClaim env-data` | survives pod deletion | yes, every pod of that environment |
| `/local-data` | `emptyDir` | dies with the pod | no, one directory per pod |

Scratch data belongs in `/local-data` because an `emptyDir` cannot be corrupted
by a second replica; anything another replica must read belongs in `/env-data`.

## Why ReadWriteMany, and why not local-path

`local-path` is node-local and `ReadWriteOnce`. Two replicas on different nodes
therefore get **different directories**, and the second claim stays `Pending` or
binds to a second volume. The requirement is the opposite: every instance of an
environment must see the same bytes whichever node it lands on.

That needs a `ReadWriteMany` provisioner. This lab runs one in the cluster: an NFS
server (`itsthenetwork/nfs-server-alpine:12`, hostPath `/srv/nfs`) plus
[nfs-subdir-external-provisioner](https://github.com/kubernetes-sigs/nfs-subdir-external-provisioner)
v4.0.2, with the class `managed-nfs-storage`.

| Action | mise | Make | Just |
| --- | --- | --- | --- |
| Start the NFS stack | `mise run k0s:storage:install-nfs` | `make k0s-storage-install-nfs` | `just k0s-storage-install-nfs` |
| Verify it | `mise run k0s:storage:check-nfs` | `make k0s-storage-check-nfs` | `just k0s-storage-check-nfs` |

Three details are not guessable from the upstream manifests, and each one cost a
failed live run:

- **The address must be the Service ClusterIP.** `kubelet` mounts the volume on
the node, and the node is outside cluster DNS, so
`nfs-server.nfs-storage.svc.cluster.local` never resolves. The pod sits in
`ContainerCreating` with no events, because the mount is retrying rather than
failing. `install-nfs` reads the ClusterIP after applying the Service.
- **The path is `/`, not `/exports`.** The server exports with `fsid=0`, which
makes `/exports` the NFSv4 pseudo-root, so a client mounting `:/exports` gets
`No such file or directory`. `mount -t nfs <ip>:/` is the one that works.
- **The address is in two places.** The upstream Deployment carries
`NFS_SERVER`/`NFS_PATH` as env vars *and* in the `nfs-client-root` volume spec.
The env vars tell the provisioner where to create subdirectories; the volume spec
is what kubelet mounts. Patching only the env vars leaves kubelet mounting the
sample `10.3.243.101:/ifs/kubernetes`. `install-nfs` sets both and reads back
both.

The node also needs the NFS mount helper: `sudo apt-get install -y nfs-common`.
Without it kubelet answers `you might need a /sbin/mount.<type> helper program`,
so `install-nfs` refuses up front and names the package.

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
`env-data: absent`.

## Step 2: install the provisioner

**Do it.** `make k0s-storage-install`

**Verify it worked.** `Fetching ...`, `Checksum verified: fe682186...`,
`Marked local-path as the default storage class`, `Provisioner is Running`.
A checksum mismatch stops with `checksum mismatch` and applies nothing.

## Step 3: redeploy so the claims bind

**Do it.** `make k0s-envs-build` then `make k0s-envs-deploy`

**Verify it worked.** `kubectl get pvc -A` shows `env-data` **Bound** in each
environment. With `managed-nfs-storage` a claim binds immediately; `local-path`
uses `WaitForFirstConsumer`, so if you are still on that class the claim stays
`Pending` until a pod uses it.

## Step 4: prove the app reads and writes it

**Do it.** `make k0s-storage-check`

**Verify it worked.** Per environment: `env-data: Bound` and
`app reads and writes /env-data`, ending in
`Storage check passed: one Bound claim per environment, read and write proven.`

The app exposes `/storage`, which prints `df -h /env-data` **and** a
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

## world-data: one volume per environment, one export

`/world-data` is the shared writable space for dev, test and qa. Production never
mounts it: a writable volume the neighbouring environments can reach is not a risk
production should take for log or metric handoff.

| Action | mise | Make | Just |
| --- | --- | --- | --- |
| Report it | `mise run k0s:world-data:state` | `make k0s-world-data-state` | `just k0s-world-data-state` |
| Create it | `mise run k0s:world-data:install` | `make k0s-world-data-install` | `just k0s-world-data-install` |
| Verify it | `mise run k0s:world-data:check` | `make k0s-world-data-check` | `just k0s-world-data-check` |

**Do it.** `make k0s-world-data-install`, then `make k0s-envs-deploy`, then
`make k0s-world-data-check`.

**Verify it worked.** `created /exports/world/dev /exports/world/test /exports/world/qa`,
`every world-data claim is Bound`, then
`world-data check passed: one volume per environment, isolated by path.`

### Why a volume per environment and not one volume with subdirectories

A PVC cannot be shared across namespaces, so "one volume for everybody" would have to
be an `nfs:` volume written directly into the Deployment. That works, but it puts the
server address in every overlay and makes the isolation a `mountPath`/`subPath`
convention inside the pod spec, where a later edit can drop it. With one
PersistentVolume per environment the isolation is a field the API validates, and the
address lives once, in `k0s/world-data/assets.yaml`, filled in by the install action.

One correction to the original design: the per-environment `fsGroup` was never going
to enforce anything. `fsGroup` is a kubelet mechanism for local and CSI volumes and is
ignored on NFS. The path does the work.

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
| provisioner stuck `ContainerCreating`, no events | kubelet cannot resolve the server name, or the path is the export root | use the ClusterIP and `/`; see the NFS notes above |
| `mount failed: exit status 32` plus `/sbin/mount.<type>` | the node lacks the NFS mount helper | `sudo apt-get install -y nfs-common` |

## Recorded evidence

- `bash scripts/test-k0s-storage.sh` prints `19 k0s storage cases passed`. It
  stubs `kubectl` and `curl`, and it asserts the checksum guard, that `state` is
  read-only, that `check` fails on an unbound claim or an unproven write, that
  `teardown` refuses without `K0S_STORAGE_ASSUME_YES`, that `install-nfs` refuses
  a node without `mount.nfs`, and that `install-nfs` refuses when the env vars are
  right but the mounted volume still carries the upstream sample.
- `bash scripts/test-k0s-rwx-proof.sh` prints `8 k0s rwx-proof cases passed`. It
  covers the pass, `--keep`, a single replica, no replicas, different bytes read
  back, nothing read back, and that usage touches no cluster.
Live run on the guest cluster, 2026-12-14:

| Step | Result |
|---|---|
| `make k0s-storage-install` | manifest fetched and checksum verified; class `local-path` created and marked default; `Provisioner is Running` |
| `make k0s-storage-state` | `storage class: local-path, default=true`, provisioner `Running` |
| `make k0s-envs-deploy` | `Deployed dev, test, qa, prod with 2 pods each.` |
| claims | `global-data` **Bound** in `em-dev`, `em-test`, `em-qa`, `em-prod`, 1Gi RWO |
| `make k0s-storage-check` | `Storage check passed: one Bound claim per environment, read and write proven.` with `app reads and writes /global-data` per environment |
| persistence | marker read `joke-app-b54976b65-k85kh 2026-12-14T12:14:35Z`; both `em-dev` pods deleted and the new pods came up as `bknd4` and `h452t`; the marker still read `k85kh 2026-12-14T12:14:35Z` |

Live run of the NFS ReadWriteMany path, 2026-12-14:

| Step | Result |
|---|---|
| `install-nfs` (before `nfs-common`) | refused with `no NFS mount helper` and named `apt-get install -y nfs-common` |
| `install-nfs` (first attempt after) | provisioner stuck in `ContainerCreating`; kubelet mounting `10.3.243.101:/ifs/kubernetes` |
| kubelet log | `Mounting arguments: -t nfs 10.3.243.101:/ifs/kubernetes`, `mount.nfs: Connection timed out` |
| node resolver | `getent hosts nfs-server.nfs-storage.svc.cluster.local` → does not resolve |
| node mount test | `<clusterIP>:/exports` → `No such file or directory`; `<clusterIP>:/` → mounts |
| `install-nfs` (final) | `Provisioner points at 10.101.176.79:/ (env and volume)`, `NFS server and provisioner are Running` |
| `check-nfs` | `NFS check passed: the ReadWriteMany path is ready.` |
| claims after the layout switch | `env-data` **Bound** in all four environments, 1Gi **RWX**, `managed-nfs-storage` |
| `make k0s-storage-check` | passed in all four with `app reads and writes /env-data` |
| `make k0s-rwx-proof` (`dev`) | `writer pod: joke-app-5b7c67b44c-dgwsd`, `reader pod: joke-app-5b7c67b44c-rjlw6`, token `20261214T220841Z-joke-app-5b7c67b44c-dgwsd` read back unchanged, `RWX proof passed` |
| `bash scripts/k0s-rwx-proof.sh qa` | writer `...-8fpss`, reader `...-bhdgs`, same token both sides, `RWX proof passed` |
| `k0s-world-data-install` | `created /exports/world/dev /exports/world/test /exports/world/qa on the NFS server`, `applied world-data volumes and claims`, `every world-data claim is Bound` |
| `k0s-world-data-check` | three PV and three claims `Bound`; `dev wrote world-data-check-1137471 into /exports/world/dev`; `world-data check passed: one volume per environment, isolated by path.` |
| production | volumes `env-data local-data` only, no `world-data` |
| dev | volumes `world-data env-data local-data` |

The persistence row is the one that matters: the marker kept the **old pod's
hostname and timestamp**, so the file lived in the claim, not in a container.

Three defects the live run exposed that the stubs could not:

- `podman save` refuses an existing archive, so a second build of any version failed
  after the first one wrote the bundle. The bundle is now removed before saving.
- `state` printed `default=` with an empty value for a missing class while this
  runbook promised `default=no`.
- `require_cluster` reported "The k0s API is not reachable" when the real cause was
  `kubectl` missing from `PATH`, which sends a reader after the wrong problem.
