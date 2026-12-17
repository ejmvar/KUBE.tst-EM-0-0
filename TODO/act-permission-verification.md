# CI for the permission model, run locally with nektos/act

**Status: planning stage, not implemented.** The permissions themselves are real and
verified live; what is missing is a workflow that proves them on every change, and a
decision about where the verifier runs.

## The need

`bash scripts/rustfs.sh verify` already answers the right question: for every environment,
`write=200 read=403 list=403 cross-bucket=403`. Today a human runs it. Two ways that fails
later:

- a policy is edited, the cluster is re-applied, and nobody re-runs the check;
- the check is run against a cluster where the keys were never recreated, so it passes for
  the wrong reason.

A workflow closes both, but only if it is runnable without GitHub-hosted runners: the
cluster is a libvirt guest on one workstation.

## What the job has to prove

1. **Creation is idempotent.** `keys` twice in a row succeeds and does not rotate
   credentials underneath running consumers.
2. **Enforcement holds** for each of `dev`, `test`, `qa`, `prod`: write succeeds, read,
   list and cross-bucket write all return 403.
3. **The check bites.** A deliberately loosened policy (adding `s3:GetObject` to one
   writer) must make the job **fail**. A verifier that cannot fail is decoration.
4. **The report runs**, so a capacity regression has a place to be noticed.

## Where the verifier runs: three shapes

| Shape | What it is | Pros | Cons |
| --- | --- | --- | --- |
| **A. Job calls `scripts/rustfs.sh`** | the workflow runs the existing script with a kubeconfig | no new code, one source of truth | needs cluster credentials in the runner; only works against this lab; `verify` shells into the pod, so it needs exec rights |
| **B. Standalone verifier container** | an image with bash, curl and the probes, pointed at an S3 endpoint with keys from env | works against any S3-compatible store, including a throwaway; no kubeconfig needed for the probes; portable to CI later | duplicate probe logic unless the script is reused; needs the image pinned by digest; secrets must be injected |
| **C. In-cluster Job** | a Job manifest that runs the same probes inside the cluster | no workstation involvement, RBAC-scoped | not runnable by `act`; the workflow would only trigger it |

The user's instinct — a separate container — is shape **B**, and it is the one that makes
the check meaningful: it tests the **endpoint and the keys**, not the code path that
happens to have cluster access. It is also the only shape that could later run unchanged
against another cluster or another object store.

Recommendation: **B for the probes, A for provisioning**, in one workflow with two jobs.
`keys` needs the cluster; verification needs only the endpoint and two keys.

## Sketch of the workflow

```yaml
name: rustfs-permissions
on: [push, workflow_dispatch]
jobs:
  provision:      # runs scripts/rustfs.sh keys against the lab (needs kubeconfig)
  verify:         # needs: provision; runs the verifier container against :30900/:443
  negative:       # needs: verify; loosens one policy, expects verify to FAIL, restores it
```

`act -j verify` must work with a `.secrets` file and no GitHub infrastructure. The
`negative` job is the interesting one: it is the test of the test.

## Things that will bite, already visible

- **The probes leave objects behind.** `verify` currently writes a probe object per
  environment; the writer key cannot delete it by design, so cleanup uses root. Any
  standalone verifier needs the same cleanup, or a bucket lifecycle rule — otherwise the
  storage report slowly fills with test artefacts, which is exactly how a monitoring system
  becomes noise.
- **The endpoint differs inside and outside the cluster** (`rustfs.rustfs.svc...` versus
  the NodePort or the TLS name). The verifier must take its endpoint from the environment,
  never hardcode it.
- **`act` runs containers with the host's Docker/Podman socket.** On this workstation that
  is podman in the guest; the workflow must not assume Docker.
- **Secret handling in `act`** is env-file based and easy to leak into logs. Keys must be
  masked, and the workflow must never echo a key.

## Acceptance criteria

- `act -j verify` green against the live lab, with no GitHub-hosted runner.
- Flipping one policy to `readwrite` makes `act -j negative` fail, and flipping it back
  makes it pass. Both demonstrated in a PR body.
- The verifier image is pinned by digest and its digest is recorded next to the workflow.
- No key is printed by any job, and the workflow fails if it would.

## Open questions

- Does `act` get a podman-compatible runner on this workstation, or does the workflow need a
  documented `--container-architecture` / socket flag?
- Should the negative test run on every push, or only on `workflow_dispatch`? It mutates IAM
  state on a shared lab.
- Who owns the verifier image, and where is it built from? It must not become a second
  implementation of the policy that can drift from the first.

## Status: act runs, both jobs proven

Both jobs ran under `nektos/act` on the workstation against the live tailnet endpoint.

`verify`:

```
|   ok   write into its own bucket: 200
|   ok   read its own object: 403
|   ok   list its own bucket: 403
|   ok   write into em-qa: 403
| ✅  Success - Main verify dev is write-only and scoped
| 🏁  Job succeeded
```

`negative` (the test of the test), with the dev policy temporarily loosened to readwrite:

```
|   ok   write into its own bucket: 200
|   FAIL read its own object: expected 403, got 200
|   FAIL list its own bucket: expected 403, got 200
| ✅  Success - Main restore the write-only policy
| 🏁  Job succeeded
```

The verifier failed exactly where it had to, the policy was restored by the `if: always()`
step, and a re-run of the verifier afterwards passed again — which is what proves the restore
actually happened rather than being attempted.

The first run also found a defect in the workflow: the negative job did not pass the cleanup
credential, so the loosened key could not delete its probe and left one object behind. Fixed,
and the leftover removed.

### Why act looked broken before, and what it really was

`podman system service` segfaults when started from a shell with no session bus, and podman is
in rootless mode, so there is no always-running daemon: the socket exists only while
`podman.socket` is active. The real cause was simpler and my diagnosis was incomplete:
`XDG_RUNTIME_DIR` was unset in that shell, so podman looked in the wrong place, and
`systemctl --user` could not reach the bus at all. With the socket started from a login session
and `DOCKER_HOST` pointing at it, act worked on the first try.

`TEST-DOCKER-PODMAN_not-always-running.sh` is the right diagnostic: it restarts
`podman.socket`, prints its status, and probes the socket with
`curl --unix-socket ... http://d/_ping`. A `_ping` that prints `OK` is the precondition for
act, and it is worth running before blaming the workflow.

## Alternative considered: a Kubernetes Job instead of act

The question was whether a Job gives something act does not. The short answer: it covers a
different need, and that need is not "a developer testing directly".

### Cost of the Job

| Item | Cost |
| --- | --- |
| Manifest | ~60 lines: Job, container, `envFrom` the environment's key secret, `backoffLimit: 0`, `ttlSecondsAfterFinished` |
| Image | the verifier uses bash arrays, so `curlimages/curl` is not enough; either build and pin a small image (bash + curl) or rewrite the verifier in POSIX sh |
| Credentials | the writer key lives in `em-<env>`, the cleanup key is the root key in `rustfs`: a Job cannot mount a Secret across namespaces, so either one Job per environment namespace plus a copy of the cleanup key, or one Job in `rustfs` with every key copied there. This is the real complication, not the YAML |
| Runners | Make, Just and mise entries plus an explanation script, per the repository protocol |
| Results | `kubectl logs` and a Job condition; no pass/fail UI, and a failed Job must be deleted before it can run again |
| Failure modes | image pull, secret mounting, TTL expiry deleting the evidence, a second Job colliding on the same probe path |

### Cost of act (as it stands)

| Item | Cost |
| --- | --- |
| Setup | act binary, an active `podman.socket`, `DOCKER_HOST`, a 500 MB runner image |
| Secrets | one env file outside the repository |
| Failure modes | socket not running, first-run image prompt without a TTY, image pull, and a container-only network that cannot reach a tailnet-only endpoint |

### Where act's config lives, and why it is yours to edit

act reads a user config from `$XDG_CONFIG_HOME/act/actrc`, falling back to `~/.config/act/actrc`
when `XDG_CONFIG_HOME` is unset, and a project config from `./.actrc`.

This explains a confusing message from an earlier run: act reported a path under a tool-specific
prefix, not `~/.config`, because `XDG_CONFIG_HOME` was set to that prefix in that shell. Same file
name, different base directory.

Minimal content for this lab:

```
-P ubuntu-latest=catthehacker/ubuntu:act-latest
--container-architecture linux/amd64
```

It is the user's file because it changes how every project's act runs behave: which image is the
runner, which architecture, and where the artifact server binds. A tool that rewrote it would
change behaviour for repositories it was not asked about.

A project `./.actrc` is the better place for anything repository-specific. act applies flags that
reach host resources from it only when `--trust-project-actrc` is passed on the command line, so a
cloned repository cannot change how your host is used without you saying so.

On `--network`: in act 0.2.99 the flag already defaults to `host`, so passing it is redundant
rather than mandatory. It is kept explicit so the requirement is visible in the command instead of
being an inherited default nobody notices. What matters is that a container-only network cannot
reach a tailnet-only endpoint, and that failure looks exactly like a permissions failure.

### Do both?

No, and the reason is that the two wrappers do not add distinct coverage — they add distinct
*entry points* for the same check. The coverage comes from the verifier script, which is already
one artifact. Each extra wrapper adds a way to run it, a way to misconfigure it, and a place
where the "how" can drift from the "what".

What each entry point is actually for:

- **A developer testing directly** already has the shortest path: `bash
  scripts/rustfs-verify-remote.sh dev` with four environment variables. No Job is needed, and a
  Job would be slower and harder to read than that.
- **Automated, CI-shaped** runs are what act provides, and the negative job exists there.
- **Unattended, in-cluster** runs are the only thing a Job adds: verifying the permission model
  from inside the cluster on a schedule, or from a CI system that has neither the tailnet nor
  kubectl. That is a real need, and it is not the current one.

### Recommendation

Keep the script as the single source of truth, keep act as the only wrapper, and add a Job only
when something must run it without a workstation. If that happens, the Job must call the same
script inside a pinned image — never a second implementation of the four rules.

One cheap improvement worth more than a Job: make the verifier loop over every environment
instead of taking one argument, so a single run covers dev, test, qa and prod and a partial pass
is impossible.
