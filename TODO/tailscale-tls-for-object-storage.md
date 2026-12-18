# TLS access to the object store from the workstation

**Status: implemented for the workstation path; the CI runner piece is still planned.** The
trade-off below was accepted: reaching the store now depends on tailnet membership, and a
fresh clone needs the guest enrolled and the workstation in the tailnet.

What is done: the guest is enrolled as `lab-k0s`, Tailscale Serve terminates TLS on 443 with
a real certificate, the NodePort is gone, and `make k0s-rustfs-serve` makes the exposure
reproducible instead of a hand-typed command.

What is not: the runner. `act-runner-key` exists but is unused; the CI container will need to
join the tailnet before it can verify permissions, which is the next planning page's problem.

## The gap

The S3 API is reachable from the workstation at `http://<guest ip>:30900` — a NodePort over
plain HTTP. Two consequences:

1. **Credentials cross the lab network in the clear.** SigV4 sends the access key in a
   header and never the secret, but a signed request can be replayed within its window, and
   on a shared bridged network (`virbr0`) that window is not theoretical.
2. **No name.** Every tool and every example needs an IP literal, and nothing on the
   workstation can reason about the endpoint as an identity.

This is a lab-only shortcut and `docs/phase-8-object-storage.md` says so. It should not
reach anything that matters.

## Options

| Option | Transport encrypted | Real TLS | Name | New moving parts | Notes |
| --- | --- | --- | --- | --- | --- |
| **Tailscale, tailnet only** (drop the NodePort) | yes, WireGuard | no | yes, MagicDNS | Tailscale on the guest and on each client | Closest to "nothing new in the cluster": the tunnel is the security boundary |
| **Tailscale Serve + `tailscale cert`** | yes | yes, `*.ts.net` | yes | Tailscale plus `RUSTFS_TLS_PATH` or Serve's own TLS termination | Gives a real certificate and keeps the cluster untouched |
| **Ingress + cert-manager** | yes | yes, internal CA | yes, `s3.lab.internal` | ingress controller, cert-manager, CA bootstrap | The portable answer, and the most work in a one-node lab |
| **`RUSTFS_TLS_PATH` with a self-signed cert** | yes | yes, untrusted | IP or name | a cert to mount and a CA to distribute | Smallest change, worst ergonomics: every client needs the CA |

## Why Tailscale is attractive here, and what it does not do

It solves the transport problem without adding anything to the cluster: the tunnel is
outside Kubernetes, so no manifest changes and no controller to keep alive. The guest is
already reachable at `192.168.122.81`, so a tailnet address does not change the lab's
topology, it hardens the path.

What it cannot do is change the **authorization** model. Per-environment write-only keys
stay exactly as they are; Tailscale decides *who can open a socket*, not *what a key may
write*. Anyone who can reach the endpoint still needs a key, and a leaked key is still a
leaked key.

Two costs to accept deliberately:

- **Reproducibility moves.** Reaching the store depends on tailnet membership. A CI runner
  then needs a Tailscale auth key, which is a new secret with cluster-reaching power.
- **A second identity system.** Machine auth (Tailscale) and data auth (S3 keys) must both
  be understood to reason about access, and the failure modes differ.

## Plan, in order

1. **Verify the premise.** Confirm whether Tailscale exists in the guest today. It is not
   installed as part of any phase; do not assume it.
2. **Decide the boundary.** Tailnet-only (remove the NodePort) or tailnet in addition to the
   NodePort. Removing the NodePort is the security-meaningful option and the one that makes
   the tunnel load-bearing.
3. **Spike, with a stop condition.** Install Tailscale in the guest, expose the S3 port with
   `tailscale serve`, obtain a certificate with `tailscale cert`, and prove one signed
   request from the workstation over HTTPS. If the certificate name cannot match what the
   clients expect, stop and take the Ingress route instead.
4. **Only then** decide whether `RUSTFS_TLS_PATH` is needed at all: if Serve terminates TLS,
   the store keeps speaking HTTP on loopback and no manifest changes.

## Acceptance criteria for this to be done

- A signed S3 request from the workstation succeeds over `https://` with no `-k` and no
  `--insecure`.
- The NodePort over plain HTTP either no longer exists or is documented as reachable only
  from the guest itself.
- `curl http://<guest ip>:30900/` from the workstation fails, and the runbook says that is
  the expected result.
- `scripts/rustfs.sh verify` still passes unchanged: TLS must not alter the key model.

## Open questions

- Does the lab have any other consumer that depends on the IP literal today?
- Is a tailnet acceptable for a repository whose whole point is that a fresh clone runs the
  same way? If not, the Ingress route is the honest choice and Tailscale stays a personal
  convenience.

## Recording

The full reasoning — what TLS actually requires, the five options compared, what removal would
simplify and complicate, and the triggers to revisit — is in
`docs/TLS-Tailscale-services-dependency.md`.
