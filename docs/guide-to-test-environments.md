# Guide: testing every environment

For whoever operates this lab and needs to answer one question honestly: **is each environment
actually working, and is it actually isolated from the others?**

Everything here is read-only unless a step says otherwise, and every command is followed by what
a correct result looks like, because "it printed something" is not a result.

## Where to run things

| Task | Workstation | Guest (`lab-k0s`) |
| --- | --- | --- |
| `make` / `mise` runners | yes | yes, after `export PATH="$HOME/.local/bin:$PATH"` |
| `kubectl` against the cluster | only with a workstation kubeconfig | always |
| `kubectl port-forward` | with a workstation kubeconfig | always |
| libvirt / VM state | yes (`vm-provision.sh`) | no |
| Tailscale Serve | no | yes |

The guest is `192.168.122.81`, enrolled in the tailnet as `lab-k0s`. From the workstation:

```bash
VM_HOST=192.168.122.81 bash scripts-helpers/guest-run.sh <command...>
```

That helper exists because a non-interactive SSH command gets neither `~/.local/bin` nor the mise
shims. It is the difference between "the cluster is broken" and "the tool is not on `PATH`".

## Prerequisites on the workstation

Running the checks from the workstation needs three things that the guest already has, and the
first failure is almost always one of them missing:

```bash
# 1. a kubeconfig whose server points at the guest, not at localhost
VM_HOST=192.168.122.81 make k0s-kubeconfig

# 2. tell the workflow where it is
export K0S_KUBECONFIG=~/.kube/em-k0s.conf

# 3. kubectl on PATH, which in this repository means through mise
mise exec -- kubectl get nodes
```

With those, `make k0s-rustfs-verify-all` works from the workstation and defaults the endpoint to
`https://lab-k0s.tailf9cefb.ts.net`. Without them it stops on the first one it finds missing and
names it, instead of failing per environment with a message that looks like a missing key.

The kubeconfig matters more than it looks: the guest's own admin kubeconfig points at
`localhost`, so copying it to the workstation produces a file that cannot work. That is what
`k0s-kubeconfig` rewrites, and why it verifies the result before telling you it is done.

## `k0s` and `k0sctl` are different tools

`k0sctl` in `mise ls` is a cluster lifecycle tool: it creates and upgrades clusters. It cannot
tell you whether **this** node's controller is healthy, which is what `k0s status` answers, and
it is not what the runbooks call.

`k0s` itself is not installed system-wide and does not come from mise: it is downloaded into the
checkout at `~/em-lab/.k0s/bin/k0s`, pinned by version and SHA256, because the lab must run the
same binary an operator can reinstall. That is why `sudo -n k0s status` fails on a healthy
cluster, and why the next section exists.

## The `PATH` trap, once and for all

`k0s` is **not** installed system-wide. It lives inside the checkout, at
`~/em-lab/.k0s/bin/k0s`. `sudo -n k0s status` therefore answers `k0s: command not found`, and
that says nothing about the cluster.

Correct, from the guest:

```bash
cd ~/em-lab
sudo -n .k0s/bin/k0s status
```

Expected, and every line matters:

```
Version: v1.37.3+k0s.0
Process ID: 918
Role: controller
Workloads: true
Kube-api probing successful: true
```

`Kube-api probing successful: true` is the line that says the control plane answers. If `Version`
prints but probing says `false`, the processes are up and the API is not: look at
`sudo -n journalctl -u k0scontroller --since '-5 min'` before touching anything else.

Or from the workstation, which handles the path for you:

```bash
make k0s-status-remote        # requires VM_HOST=192.168.122.81
```

The same rule covers every tool that comes from mise: `kubectl`, `k0s`, `kind`, `just`. When one
of them is "missing", check `command -v` before believing the cluster is down.

## 1. Cluster, in one command

```bash
# guest
kubectl --kubeconfig ~/em-lab/.k0s/admin.conf get nodes
```

Expected: one line, `lab-k0s   Ready   control-plane   <age>   v1.37.3+k0s`.

`NotReady` means the node's kubelet or runtime is unhappy; `Ready` with no pods anywhere means the
next step will tell you why.

## 2. Every environment at once

```bash
# guest
cd ~/em-lab && bash scripts/k0s-storage.sh check
```

Expected, four times over, then a verdict:

```
em-dev/env-data: Bound
em-dev: app reads and writes /env-data
...
Storage check passed: one Bound claim per environment, read and write proven.
```

This one command answers three questions per environment: the claim is bound, the app really
wrote and read a file, and the volume is the shared NFS one. It fails loudly on each.

## 3. The environments by hand, when you want to see it

Use this when the automated check fails and you need to know *where*.

```bash
# guest
NS=em-dev
kubectl --kubeconfig ~/em-lab/.k0s/admin.conf -n $NS get pods
kubectl --kubeconfig ~/em-lab/.k0s/admin.conf -n $NS get pvc
bash scripts/k0s-envs.sh request dev /storage
```

Expected from the app: `data dir: /env-data`, a `df` block, and
`write+read: ok (joke-app-… <timestamp>)`. The write-then-read proof is the part that matters:
`df` alone would look healthy on an unmounted container filesystem.

## 4. Isolation, which is the point

Two different isolations, two different proofs.

**Between environments, on the shared volume:**

```bash
# guest
bash scripts/k0s-world-data.sh check
```

Expected: `dev wrote world-data-check-<n> into /exports/world/dev` and
`world-data check passed: one volume per environment, isolated by path.`

That marker must exist in the dev directory on the server and in **no other** environment's
directory. If it appears elsewhere, the isolation is broken regardless of what the manifests say.

**Between replicas of one environment, on the shared claim:**

```bash
# guest
bash scripts/k0s-rwx-proof.sh dev
```

Expected: `RWX proof passed: a file written by <pod A> was read by <pod B>.` The token embeds the
writer's pod name, so a pod reading its own file cannot pass. A claim stuck at one replica prints
`need two running replicas` — that is a deployment problem, not a volume problem.

## 5. The object store: permissions for all four environments

```bash
# guest
export K0S_KUBECONFIG=~/em-lab/.k0s/admin.conf
export RUSTFS_ENDPOINT=https://lab-k0s.tailf9cefb.ts.net
bash scripts/rustfs-verify-all-envs.sh
```

Expected, per environment:

```
--- dev
  ok   write into its own bucket: 200
  ok   read its own object: 403
  ok   list its own bucket: 403
  ok   write into em-qa: 403
Permission model holds for dev.
...
Permission model holds for all 4 environments: dev test qa prod
```

Four right answers per environment. `write=200` alone proves nothing: the whole point is that the
same key **cannot** read back, list, or cross into a neighbour.

Then capacity and growth:

```bash
bash scripts/rustfs-report.sh
```

Expected: a row per environment with bytes used and the last hour/day/week, plus
`shared export: X used, Y free of Z` and a percentage. The percentage is the number that decides
whether retention is doing its job.

## 6. The backend suite

The one component whose tests need a real environment, because they run Python, not a cluster:

```bash
make backend-test-local      # cd backend && uv run --group dev pytest tests/test_app_local.py -q
```

Expected: `3 passed in 0.10s`. `uv` can come from mise, which is how this workstation has it.

This is separate from the cluster checks on purpose: the three tests cover the app's local mode,
and their result says nothing about whether the deployed pods work. Both matter, and neither
substitutes for the other.

## 7. TLS from the workstation

```bash
curl -s -o /dev/null -w '%{http_code} %{ssl_verify_result}\n' https://lab-k0s.tailf9cefb.ts.net/
```

Expected: `403 0`. The `403` is the store refusing an anonymous request; the `0` is a verified
certificate. `403 1` means the certificate is not trusted; `000` means nothing answered.

## 8. After a reboot, in this order

```bash
# workstation
bash scripts/vm-provision.sh autostart     # autostart enabled
bash scripts/vm-provision.sh state         # vm running + guest ip
# guest
sudo -n .k0s/bin/k0s status                # Kube-api probing successful: true
bash scripts/k0s-storage.sh check
bash scripts/k0s-world-data.sh check
bash scripts/k0s-rwx-proof.sh dev
bash scripts/rustfs.sh check
```

That sequence is ordered on purpose: each step needs the previous one to be true, so the first
failure is the real cause instead of the seventh symptom.

## The object store console, if you need it

The console is not published. It has administrative rights and lives behind no additional gate,
so it is reached on demand:

```bash
make k0s-rustfs-console      # kubectl port-forward, lives while the command runs
```

Then open `http://127.0.0.1:9001` and sign in with the credentials in `rustfs-root`:

```bash
kubectl -n rustfs get secret rustfs-root -o jsonpath='{.data.access-key}' | base64 -d; echo
kubectl -n rustfs get secret rustfs-root -o jsonpath='{.data.secret-key}' | base64 -d; echo
```

Ctrl-C closes the tunnel; nothing stays open.

## When something fails

| Symptom | What it means | First thing to try |
| --- | --- | --- |
| `k0s: command not found` | the binary is in the checkout, not on `PATH` | `sudo -n .k0s/bin/k0s status` |
| `kubectl` hits `localhost:8080` | no kubeconfig selected | `export K0S_KUBECONFIG=~/em-lab/.k0s/admin.conf` |
| `claim Pending` | no consumer, or the provisioner is down | `kubectl -n nfs-storage get pods` |
| `did not prove /env-data access` | the app cannot write the volume | `kubectl -n <ns> logs deploy/joke-app` |
| `need two running replicas` | one pod is not Ready | `kubectl -n <ns> get pods` |
| `write=403` in the verifier | the key has no policy, or the policy is wrong | `bash scripts/rustfs.sh keys` |
| `get=200` in the verifier | a key can read what it wrote: policy too broad | restore the writer policy, then re-run |
| `403 1` from curl | certificate not trusted | check `tailscale status`, then `make k0s-rustfs-serve` |
| `000` from curl | nothing listening on 443 | `tailscale serve status` in the guest |
