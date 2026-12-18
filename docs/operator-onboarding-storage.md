# Operator onboarding: storage in the k0s lab

**Audience:** whoever operates the lab cluster. Every step says where to run it and
what a correct result looks like. Nothing here changes the cluster.

Current state: `managed-nfs-storage` is the default StorageClass, so `/env-data` is
`ReadWriteMany` over NFS; each environment has a claim named `env-data` at 1Gi and a
pod-local `emptyDir` at `/local-data`. `/world-data` in
[the last section](#target-layout-local-data-env-data-world-data) is **not
implemented yet**, and this page marks it explicitly so nobody greps for a
directory that does not exist.

## Step 0: know which machine you are on

| Where | What runs there |
|---|---|
| Workstation (`qq-l230`) | `make`, `mise`, the repository, `kubectl` from mise |
| Guest (`lab-k0s`, 192.168.122.81) | the k0s cluster, `~/.local/bin/mise`, the repository clone |

The two commands people confuse:

- `make k0s-cluster-state` needs to run **inside the guest**.
- From the workstation, use `VM_HOST=<address> make k0s-status-remote`.

## Step 1: make `kubectl` work

### The failure this fixes

```
$ kubectl get pvc -A
E... "Couldn't get current server API group list" err="Get \"http://localhost:8080/api?timeout=32s\": dial tcp 127.0.0.1:8080: connect: connection refused"
```

Two different causes produce that line, and the second is the trap:

1. **No `KUBECONFIG` at all.** `kubectl` then falls back to `http://localhost:8080`,
   where nothing listens. That is exactly the error above.
2. **A kubeconfig copied verbatim from the guest.** k0s writes
   `server: https://localhost:6443`, which only resolves *inside* the guest, so the
   same file fails on the workstation.

### From the guest

```bash
ssh qq@192.168.122.81
cd ~/em-lab
alias k='~/.local/bin/mise exec -- kubectl --kubeconfig .k0s/admin.conf'
k get pvc -A
```

Or the supported path, which also fixes `PATH` for you:

```bash
make k0s-storage-state
make k0s-storage-check
```

### From the workstation

```bash
make vm-ip                                   # prints the guest address
VM_HOST=192.168.122.81 make k0s-kubeconfig   # writes ~/.kube/em-k0s.conf
export KUBECONFIG=$HOME/.kube/em-k0s.conf
kubectl get pvc -A
```

**What the script does and why it is needed:** it reads
`~/em-lab/.k0s/admin.conf` from the guest and rewrites only the `server:` line from
`localhost`/`127.0.0.1` to the guest address. The API already listens on every
interface, so nothing else changes. It refuses to install a file whose server is
still loopback, because that file would silently point at the wrong machine.

**Expected result:** four lines, one per environment, each `Bound`:

```
NAMESPACE   NAME       STATUS   VOLUME   CAPACITY   ACCESS MODES   STORAGECLASS
em-dev      env-data   Bound    pvc-...  1Gi        RWX            managed-nfs-storage
```

## Step 2: verify activation

Storage is "activated" when three things are true, and each has its own check.

| What | Command | Correct result |
|---|---|---|
| the class exists and is the default | `kubectl get sc` | `local-path (default)` |
| the provisioner runs | `kubectl -n local-path-storage get pods` | one pod `Running` |
| each claim is bound | `kubectl get pvc -A` | `Bound` in `em-dev`, `em-test`, `em-qa`, `em-prod` |

One shortcut does all three, inside the guest:

```bash
make k0s-storage-state
```

Expected:

```
provisioner: v0.0.30 (local-path-storage)
storage class: managed-nfs-storage, default=true
provisioner pod: Running
  em-dev/env-data: Bound
  em-test/env-data: Bound
  em-qa/env-data: Bound
  em-prod/env-data: Bound
```

A claim stuck in `Pending` under `managed-nfs-storage` is a real failure: the NFS
provisioner binds immediately. Only `local-path` waits for a consumer.

## Step 3: verify the pods actually access it

A `Bound` claim says the volume exists. It does not say the app can use it. Ask the
app:

```bash
# inside the guest
bash scripts/k0s-envs.sh request dev /storage
```

Expected, and every line matters:

```
data dir: /env-data
(Served by: joke-app-xxxxxxxxx-xxxxx)
Filesystem      Size  Used Avail Use% Mounted on
/dev/vda1        39G  ...
write+read: ok (joke-app-xxxxxxxxx-xxxxx 2026-...Z)
```

- `Filesystem` must be the node's disk, not `overlay`. `overlay` means the volume is
  not mounted and `df` is describing the container.
- `write+read: ok` is the part that cannot be faked by a mount that is read-only.

All four environments at once, with the verdict:

```bash
make k0s-storage-check
```

Expected final line:
`Storage check passed: one Bound claim per environment, read and write proven.`

### The proof that distinguishes storage from a container directory

Write through one replica and read through the other:

```bash
# 1. write through the Service (any replica may answer)
bash scripts/k0s-envs.sh request dev /storage
# 2. note the marker line, for example: joke-app-abc 2026-12-14T12:14:35Z
# 3. delete both pods so new ones take over
kubectl --kubeconfig .k0s/admin.conf -n em-dev delete pod -l app=joke-app
kubectl --kubeconfig .k0s/admin.conf -n em-dev wait --for=condition=Ready pod -l app=joke-app --timeout=180s
# 4. read again
bash scripts/k0s-envs.sh request dev /storage
```

**Correct result:** the marker still shows the **old** pod's hostname and the
**old** timestamp. If the timestamp is new, the file was written to the container
filesystem and is lost on restart.

## Step 4: verify status while it runs

| Question | Command |
|---|---|
| how much is used per claim | `kubectl get pvc -A` (capacity) and the `df` line from `/storage` |
| did a mount fail | `kubectl get events -A --sort-by=.lastTimestamp \| tail -20` |
| is a pod restarting | `kubectl get pods -A` (the `RESTARTS` column) |
| what the node filesystem says | inside the guest: `sudo du -sh /opt/local-path-provisioner` |

Reading restarts without guessing:

```bash
VM_HOST=192.168.122.81 make k0s-status-remote SECTION=workloads
```

It prints restart counts and the last termination reason per lab pod. `Unknown` on
every pod at the same instant means the container runtime restarted, not a crash
loop.

## Target layout: /local-data, /env-data, /world-data

This is the agreed design. `/local-data`, `/env-data` and `/world-data` are all
**implemented**; `/world-data` exists in dev, test and qa only, never in production.

| Path | Lifetime | Sharing | Access policy |
|---|---|---|---|
| `/local-data` | ephemeral (`emptyDir`) | none, per pod | scratch for the pod; lost with it, by design |
| `/env-data` | durable (RWX, NFS) | every replica of the **same** environment, on any node | read and write; one claim per environment, so one environment never mounts another's |
| `/world-data` | durable | one shared volume, **one subdirectory per environment** | write and read only inside `/world-data/<env>/`; disabled in production to prevent injection; in development it is used to generate stress for the environment |

### How the per-environment isolation is enforced, not just agreed

- `/env-data`: `nfs-subdir-external-provisioner` creates **one directory per claim**,
  so `em-dev` mounts its own and cannot address another environment's path at all.
- `/world-data`: one volume, but each environment gets its own PersistentVolume over
the same export, rooted at `/world/<env>`. Because the pod's own mount starts at its
directory, it cannot name a sibling path at all. The earlier idea of a per-environment
`fsGroup` would have enforced nothing: `fsGroup` is a kubelet mechanism for local and
CSI volumes and is ignored on NFS.

### Why not `local-path` for these

`local-path` is `ReadWriteOnce` and node-local. Two replicas on **different** nodes
cannot share it, which is the requirement here. It stays useful for `/local-data`
style scratch and for node-local caches where locality is the point.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `kubectl` hits `localhost:8080` | no `KUBECONFIG` | `export KUBECONFIG=$HOME/.kube/em-k0s.conf` |
| `kubectl` from the host cannot connect | kubeconfig still points at `localhost` | rerun `make k0s-kubeconfig` |
| claim `Pending` | `WaitForFirstConsumer`, no consumer yet | `make k0s-envs-deploy` |
| `df` shows `overlay` | volume not mounted | check `volumeMounts` in `k0s/base/backend.yaml` |
| `write+read: failed` | volume read-only or missing | read the error text from `/storage` |
| `kubectl is not on PATH` | ran outside mise | `make ...` or `mise exec -- kubectl ...` |

## Not proven yet

- `RWX` across two nodes: the lab has one node, so cross-node sharing cannot be
  tested here until a second node exists. What is proven is that both replicas of an
  environment mount the same NFS-backed claim.
- `/world-data`: implemented and verified; production has no claim and no mount.
