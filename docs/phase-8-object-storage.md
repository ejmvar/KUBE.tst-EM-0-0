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
| S3 API | `http://rustfs.rustfs.svc.cluster.local:9000` in cluster; `https://lab-k0s.<tailnet>.ts.net` from the workstation |
| Console | `:9001` in cluster only |
| Workstation path | Tailscale Serve, TLS terminated with the tailnet certificate. **No NodePort** |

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
| Create the keys | `mise run k0s:rustfs:keys` | `make k0s-rustfs-keys` | `just k0s-rustfs-keys` |
| Prove enforcement | `mise run k0s:rustfs:verify` | `make k0s-rustfs-verify` | `just k0s-rustfs-verify` |
| Explain it | `mise run k0s:rustfs:explanation` | `make k0s-rustfs-explanation` | `just k0s-rustfs-explanation` |
| Test it | `mise run k0s:rustfs:test` | `make k0s-rustfs-test` | `just k0s-rustfs-test` |
| Apply retention | `mise run k0s:rustfs:retention` | `make k0s-rustfs-retention` | `just k0s-rustfs-retention` |
| Storage report | `mise run k0s:rustfs:report` | `make k0s-rustfs-report` | `just k0s-rustfs-report` |
| Explain the report | `mise run k0s:rustfs:report:explanation` | `make k0s-rustfs-report-explanation` | `just k0s-rustfs-report-explanation` |
| Test the report | `mise run k0s:rustfs:report:test` | `make k0s-rustfs-report-test` | `just k0s-rustfs-report-test` |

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
| Workstation | `https://lab-k0s.tailf9cefb.ts.net` | whichever key the task needs |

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

## The admin plane: proven, and not MinIO's

RustFS documents MinIO **data-format** compatibility, which says nothing about the
administration API — and it does not reuse it. The paths are `/rustfs/admin/v3/...`, not
`/minio/admin/v3/...`, so a MinIO client calling the MinIO paths would have failed at the
first step and the key model would have stalled there.

A MinIO client is not needed either. `curl` signs SigV4 natively and ships inside the
RustFS image, so provisioning needs no second image, no download, and nothing installed
on any workstation:

```bash
curl --aws-sigv4 aws:amz:us-east-1:s3 --user "$AK:$SK" ...
```

The contract below is what answered 200 on a live server, tried in this order:

| Step | Call | Body |
| --- | --- | --- |
| create user | `PUT /rustfs/admin/v3/add-user?accessKey=<ak>` | `{"secretKey":"<sk>","status":"enabled"}` |
| create policy | `PUT /rustfs/admin/v3/add-canned-policy?name=<name>` | the policy document |
| attach policy | `POST /rustfs/admin/v3/idp/builtin/policy/attach` | `{"policies":["<name>"],"user":"<ak>"}` |
| list users | `GET /rustfs/admin/v3/list-users` | — |
| remove user | `DELETE /rustfs/admin/v3/remove-user?accessKey=<ak>` | — |

Three shapes that look right and are not: `add-user` takes JSON, never the raw secret;
`attach` is `POST` (a `PUT` falls through to the S3 handler and answers
`501 NotImplemented`); and `attach` reads `policies`/`user`, not
`policyName`/`userOrGroup`.

**Enforcement, observed.** With a user holding a policy of `s3:PutObject` on one bucket
and nothing else:

```
put=200   get=403   list=403
```

That is the whole requirement: an environment can write, and cannot read back or
discover what is there. A user with no policy attached answered `403` to all three, so
the store fails closed.

## Capacity and growth

`make k0s-rustfs-report` answers the question that matters before any retention rule can be
written: how much is stored and how fast it grows.

```
environment  objects       used    last-1h   last-24h    last-7d per-hour-24h
dev             1        5 B        5 B        5 B        5 B        0 B
...
total stored: 20 B
shared export: 10 GiB used, 27 GiB free of 37 GiB
shared export is 27% full; every environment shares this capacity
```

The growth columns come from the objects' own `LastModified` timestamps, so the report needs
no history and no previous run: an ISO-8601 timestamp is ordered text, so comparing prefixes
is a valid interval test and one `awk` pass produces all three windows.

The last line is the one to keep in view. The export is a single filesystem: at 100% every
environment fails at once, including the ones that were behaving. That is why retention is
not cosmetic here.

## TLS and how the workstation reaches it

The NodePort is gone. The guest is enrolled in the tailnet as `lab-k0s`, and
`make k0s-rustfs-serve` points Tailscale Serve at the S3 ClusterIP:

```
https://lab-k0s.tailf9cefb.ts.net (tailnet only)
|-- / proxy http://10.98.57.190:9000
```

Serve terminates TLS with a real certificate for that name; the store keeps answering plain
HTTP on the ClusterIP, which nothing outside the node can reach. Verified from the
workstation: an anonymous request answers `403` with `ssl_verify_result=0`, so no `-k` is
needed, and a signed request with the supervisor key answers `200`.

Two details that cost a failed attempt each:

- **Serve must point at the ClusterIP, not the removed NodePort.** After deleting the
  NodePort the proxy still forwarded to `127.0.0.1:30900` and answered `502`.
- **The first HTTPS attempt fails while the certificate is being fetched.** Serve gets the
  certificate lazily, so the first request sees a temporary one and a client that verifies
  fails with `tls=1`. Retry, and it verifies.

The accepted cost is real: reaching the store now depends on tailnet membership. A fresh
clone needs the guest enrolled and the workstation in the tailnet, and a CI runner will need
its own auth key. That trade was made deliberately to remove an unencrypted path; keeping the
NodePort alongside would have made the tunnel decorative.

## Retention

`make k0s-rustfs-retention` applies an S3 lifecycle rule per bucket and **reads it back**: a
rule the server accepted but did not store would leave the export growing while the output
claimed an expiry.

| Environment | Default window | Override |
| --- | --- | --- |
| `dev` | 3 days | `RUSTFS_RETENTION_DEV` |
| `test` | 7 days | `RUSTFS_RETENTION_TEST` |
| `qa` | 7 days | `RUSTFS_RETENTION_QA` |
| `prod` | 30 days | `RUSTFS_RETENTION_PROD` |

The defaults are a starting point, not doctrine: the report's `per-hour-24h` column is what
should size them. A window shorter than the growth rate means data disappears before anyone
reads it; a window longer than the export can hold means the export fills anyway.

```
em-dev: objects expire after 3 days
em-test: objects expire after 7 days
em-qa: objects expire after 7 days
em-prod: objects expire after 30 days
Retention applied. The storage report shows whether it is holding.
```

## Roadmap

Done: the admin plane, the buckets, the keys, the per-environment enforcement and the
capacity report. Still open, each with its own planning page:

1. **TLS for the workstation** — `TODO/tailscale-tls-for-object-storage.md`. The NodePort is
   plain HTTP; Tailscale would encrypt the transport and supply a name, and would not change
   the key model.
2. **Retention rules** — nothing expires today. A lifecycle rule per bucket is the fix; the
   report above is what should decide the window.
3. **CI for the permission model** — `TODO/act-permission-verification.md`. A verifier that
   runs under `nektos/act`, plus a negative test that proves the verifier can fail.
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
| admin plane | `list-users` 200, `add-user` 200, `add-canned-policy` 200, `attach` 200 |
| enforcement | writer user: `put=200 get=403 list=403`; a user with no policy: `403` on all three |
| cleanup | probe user, policy and bucket removed; `list-users` back to `{}` |
| `keys` | one bucket per environment, one key per environment, one supervisor key |
| `verify` | `dev`, `test`, `qa`, `prod` each `write=200 read=403 list=403 cross-bucket=403  write-only, scoped, enforced` |
| `retention` | `em-dev` 3 days, `em-test` 7, `em-qa` 7, `em-prod` 30, each read back from the server |
| `serve` | `serving https://lab-k0s.tailf9cefb.ts.net -> http://10.98.57.190:9000 (tailnet only)` |
| TLS from the workstation | anonymous `403` with `ssl_verify_result=0`; signed list with the supervisor key `200`; missing object `404` |
| plain NodePort | refused (`curl http://lab-k0s:30900/` → `000`), as intended |

**Why Tailscale and not an ingress:** the reasoning, the alternatives and the conditions that
would reverse the decision are in
[docs/TLS-Tailscale-services-dependency.md](TLS-Tailscale-services-dependency.md). The short
version: TLS itself needs no VPN, but Tailscale is the only option here that supplies a
certificate clients already trust *and* removes the plain port in one move.
