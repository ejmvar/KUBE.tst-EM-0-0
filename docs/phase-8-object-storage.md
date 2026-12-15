# Phase 8: object storage for logs and metrics

**Goal:** one S3-compatible store in the cluster where each environment can write logs
and metrics but cannot read them back and cannot read another environment's, with the
rule enforced by the storage server rather than by application code.

Status: **install and reachability verified live.** The per-environment buckets, keys
and policies are designed below and not implemented yet; the reason is an unproven
premise, stated explicitly in the roadmap.

## Why object storage and not `/world-data`

`/world-data` is a filesystem. Whoever can mount it has the same rights as everybody
else, so "dev only writes" would be a rule in a code review. An S3 key can be created
with only `s3:PutObject` on one bucket, and then the store refuses the rest. That is
the difference between a convention and a control.

`/world-data` stays useful as shared working space; it is not the access-control
boundary, and this page should not pretend otherwise.

## Shape

| Piece | Value |
| --- | --- |
| Image | `rustfs/rustfs:1.0.7`, pinned by tag **and** digest |
| Namespace | `rustfs` |
| Volume | static `PersistentVolume rustfs-data` over the NFS export, path `/rustfs`, 5Gi |
| Runtime identity | `10001:10001`, non-root |
| S3 API | `http://rustfs.rustfs.svc.cluster.local:9000` (in cluster), `:30900` NodePort (workstation) |
| Console | `:9001` in cluster, `:30901` NodePort |

Three details are load-bearing:

- **The data directory must exist, owned by `10001:10001`, before the pod starts.** A
  dynamically provisioned directory is owned by `root` and the container cannot write
  to it. `fsGroup` does not help: it is a kubelet mechanism for local and CSI volumes
  and is ignored on NFS. `install` prepares the directory on the server for this reason.
- **The credentials are generated, not committed.** The image otherwise accepts the
  published `rustfsadmin:rustfsadmin` pair. `install` writes a random pair into the
  `rustfs-root` Secret and leaves it alone on later runs.
- **The NFS address is a placeholder in the manifest**, filled from the live Service at
  apply time. The same rule as the other volumes: the address is written down once.

## Runner map

| Action | mise | Make | Just |
| --- | --- | --- | --- |
| Report it | `mise run k0s:rustfs:state` | `make k0s-rustfs-state` | `just k0s-rustfs-state` |
| Install it | `mise run k0s:rustfs:install` | `make k0s-rustfs-install` | `just k0s-rustfs-install` |
| Verify it | `mise run k0s:rustfs:check` | `make k0s-rustfs-check` | `just k0s-rustfs-check` |
| Explain it | `mise run k0s:rustfs:explanation` | `make k0s-rustfs-explanation` | `just k0s-rustfs-explanation` |

## Step 1: install

**Do it.** `make k0s-rustfs-install`

**Verify it worked.**

```
prepared /exports/rustfs owned by 10001:10001
generated root credentials in secret rustfs-root
applied RustFS in rustfs
RustFS pod is Ready
```

## Step 2: verify

**Do it.** `make k0s-rustfs-check`

**Verify it worked.**

```
pod: Running
S3 API: answering and refusing anonymous requests (403)
RustFS check passed.
```

`403` is the useful answer: the store is listening **and** refusing. A `200` would mean
it is open. No answer at all means nothing is listening, which is a different problem.

## How each space reaches it

| From | Endpoint | Credential |
| --- | --- | --- |
| Pods in `em-dev` … `em-prod` | `http://rustfs.rustfs.svc.cluster.local:9000` | per-environment Secret, mounted as env |
| Supervisor (reads everything) | the same endpoint | `rustfs-supervisor-key` |
| Workstation | `http://<guest ip>:30900` | whichever key the task needs |

Cluster DNS resolves inside pods. That is worth saying because the NFS volume fails for
the opposite reason: `kubelet` mounts on the node, outside cluster DNS, which is why
that volume uses a ClusterIP.

## The key model (designed, not implemented)

| Key | Bucket | Allowed | Denied |
| --- | --- | --- | --- |
| writer per environment | `logs-em-<env>`, `metrics-em-<env>` | `s3:PutObject`, `s3:AbortMultipartUpload` on the bucket's prefix | `s3:GetObject`, `s3:ListBucket`, every other bucket |
| supervisor | all environment buckets | `s3:GetObject`, `s3:ListBucket` | writing |

A bucket per environment rather than one bucket with prefixes: the policy is shorter,
retention can differ per environment, and deleting an environment's data is deleting one
bucket instead of a prefix that a typo can widen.

The writer key deliberately lacks `s3:ListBucket`. An environment that cannot list
cannot discover what its neighbours wrote even if a path leaks into a log line.

## Roadmap

Not done, in the order that makes sense:

1. **Prove the admin plane.** RustFS documents MinIO *data-format* compatibility; that
   does not promise MinIO's IAM admin API. Creating users and policies needs
   `mc admin user add` to work, or the model changes to S3 bucket policies with one key
   per environment. This is a five-minute probe with a throwaway pod, and it decides
   everything below it.
2. **Create the buckets, keys and policies** for the four environments plus the
   supervisor, and store each key in the environment's namespace as a Secret.
3. **Prove enforcement, not configuration.** With an environment's writer key: a `PUT`
   must succeed, a `GET` of the same object must return `403`, and a `PUT` into another
   environment's bucket must return `403`. Anything less is a manifest with an opinion.
4. **TLS for the workstation**, which is the one thing the NodePort cannot give:
   - an Ingress controller plus `cert-manager` issuing from a lab CA, with a name such as
     `s3.lab.internal` and a real certificate, or
   - `RUSTFS_TLS_PATH` with a certificate mounted into the pod, which makes the API
     serve HTTPS directly and is simpler when there is no ingress controller.
   Prefer the Ingress: it moves TLS, the name and the port out of the store's own
   configuration, so the same manifests work unchanged on a cluster where something else
   terminates TLS. NodePort over plain HTTP stays a lab-only shortcut, and the runbook
   should keep saying so.
5. **Retention**: per-bucket lifecycle rules so a busy environment cannot fill the
   export and take the other three down with it.

## Recorded evidence

Live run on the guest cluster, 2026-12-14:

| Step | Result |
| --- | --- |
| `install` | `prepared /exports/rustfs owned by 10001:10001`, `generated root credentials in secret rustfs-root`, `applied RustFS in rustfs`, `RustFS pod is Ready` |
| `check` | `pod: Running`, `S3 API: answering and refusing anonymous requests (403)`, `RustFS check passed.` |
| reachability | `curl http://127.0.0.1:30900/` on the guest answers `403` |
