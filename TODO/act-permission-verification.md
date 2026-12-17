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

## Status update: workflow written, verifier proven, act blocked by the runtime here

`scripts/rustfs-verify-remote.sh` and `.github/workflows/rustfs-permissions.yml` exist. The
verifier was run against the live endpoint and holds:

```
ok   write into its own bucket: 200
ok   read its own object: 403
ok   list its own bucket: 403
ok   write into em-qa: 403
Permission model holds for dev.
```

`act` itself could not be exercised from this environment, and the reason is the container
runtime, not the workflow:

- `podman run` works (`podman run --rm alpine:3 echo` succeeds);
- `podman system service` **segfaults** when started from a non-session shell, so there is no
  Docker-compatible API socket for act to use;
- `/run/user/1000/podman` does not exist, because the user socket is only created by
  `podman.socket` inside a real login session.

In a normal terminal on the workstation the socket exists, and the run is:

```bash
systemctl --user enable --now podman.socket
export DOCKER_HOST="unix:///run/user/1000/podman/podman.sock"
act -j verify --network host \
    -P ubuntu-latest=catthehacker/ubuntu:act-latest \
    --secret-file .secrets/rustfs.env
```

Two things that will bite on the first run, both already hit here:

- **act asks which default image to use on first launch**, and that prompt needs a TTY. Pass
  `-P ubuntu-latest=<image>` to skip it; the answer is normally stored in `actrc`, which is a
  human-owned config file and should be edited by a person, not by a tool.
- **`--network host` is required**, because the endpoint is tailnet-only. Without it the job
  fails to connect and looks like a permissions failure, which is the worst possible false
  signal for this workflow.

Still to do: the negative job has never run, so the claim "the verifier can fail" remains a
design argument until it does.
