# TLS for the object store: what Tailscale is actually doing here

**Decision taken: keep Tailscale.** This page records why, what it costs, and what would have
to change for the answer to become "remove it". Written after the implementation, so it can be
read as a justification or as a reversal plan.

## Short answer

**TLS does not need Tailscale.** RustFS can serve HTTPS by itself with `RUSTFS_TLS_PATH` and a
certificate, and there are three other ways to get a trusted certificate to the workstation
without touching a VPN. Tailscale is doing four things, only one of which is TLS, and the other
three are why it was chosen.

## What TLS actually requires

Two separate problems, usually confused:

1. **Server identity**: the client must be able to prove it is talking to the right machine.
   That is a certificate with the right name.
2. **Client trust**: the client must already trust whoever signed that certificate. A
   self-signed certificate solves (1) and fails (2) until every client is given the CA or told
   to skip verification — and `-k` is not a solution, it makes the encryption decorative.

Everything below is a different answer to (2).

## The options

| Option | Server identity | Who trusts it | New components | Verdict here |
| --- | --- | --- | --- | --- |
| **`RUSTFS_TLS_PATH` with a self-signed cert** | cert for `lab-k0s` or the IP | nobody, until each client imports the CA | none | Smallest change; worst ergonomics; every new client repeats the ceremony |
| **`RUSTFS_TLS_PATH` with a certificate from an internal CA** | cert for a lab name | every client that mounts the CA bundle | a CA to bootstrap and keep alive, plus distribution | Honest and self-contained, but the distribution problem is the whole project |
| **Ingress controller + cert-manager** | cert for `s3.lab.internal` | clients that trust the internal CA; or public if using ACME | an ingress controller, cert-manager, a CA or ACME issuer | The portable, vendor-free answer, and the most moving parts on a single-node lab |
| **Node-local reverse proxy (Caddy/nginx)** with its own certs | cert for the lab name | same distribution problem as an internal CA | one more service, one more config | Fine, but it duplicates what Tailscale Serve does while adding certificate plumbing |
| **Tailscale Serve** | cert for `lab-k0s.<tailnet>.ts.net` | **every client, with no setup**: the certificate is issued by a public CA for a name Tailscale controls | Tailscale on the node and on each client | Chosen |

## What Tailscale does here, in order of how much it matters

1. **It removes the plain port.** The NodePort was reachable from the whole bridged lab
   network in clear text. Deleting it and serving only through the tailnet means the encrypted
   path is the *only* path. Any other option has to solve this separately with a firewall rule
   that nobody re-checks.
2. **It supplies a certificate that clients already trust.** The `<name>.ts.net` certificate
   comes from a publicly trusted CA. No CA bundle to distribute, no `-k`, no "works on my
   machine". This is the single biggest practical difference from the self-signed and
   internal-CA routes, and the reason the alternative looked cheap and turned out not to be.
3. **It supplies a stable name.** `lab-k0s.tailf9cefb.ts.net` survives the guest's IP changing
   under libvirt DHCP, which `192.168.122.81` does not.
4. **It adds a network-level gate in front of the credential check.** Two independent things
   must be wrong for someone to reach the store: not in the tailnet, and holding a key.
   Neither substitute for the other, but one is a cheap extra door.

Everything else that a VPN is usually sold for — routing, DNS takeover, remote access to the
lab — is explicitly **off** here: the node runs with `--accept-dns=false` and
`--accept-routes=false`. It is not the lab's resolver and not its gateway.

## What removing Tailscale would simplify

- **Reproducibility.** A fresh clone would not need the guest enrolled and the workstation in
  the tailnet. Today it does, and that was accepted deliberately, but it is a real cost: the
  repository is no longer self-contained.
- **CI.** The verifier workflow needs the runner to join the tailnet before it can reach the
  endpoint, which means shipping `act-runner-key` into the job. Without Tailscale, a runner
  that can reach the cluster can reach the store.
- **One less identity system.** Today, reasoning about access means knowing both tailnet ACLs
  and S3 keys, and their failure modes differ: "connection refused" and "403" send you to
  different places.
- **One less external dependency.** Certificate issuance and name resolution depend on
  Tailscale's control plane. The data plane keeps working without it, but a tailnet that
  cannot issue a certificate cannot extend this path.

## What removing Tailscale would complicate

- **You still need certificate distribution**, and that is the hard part, not the certificate
  itself. An internal CA means every client and every runner carries a bundle; a public CA
  means owning a real domain and an ACME challenge path into a libvirt guest.
- **You need something to terminate TLS.** Either the store does it (`RUSTFS_TLS_PATH`, one
  more moving part inside the container) or an ingress proxy does (a controller, an issuer, and
  their CRDs).
- **You need a network path that is not the whole lab.** Reopening a NodePort or an Ingress
  without a firewall rule undoes the first benefit above.

So removal trades one external dependency for one internal control plane plus a certificate
distribution problem. On a single-node lab, that is more components, not fewer.

## When to revisit

Switch away from Tailscale if any of these becomes true:

- someone other than this workstation must reach the store, and cannot join the tailnet;
- the lab must be reproducible from a fresh clone with no external account;
- an ingress controller and cert-manager are introduced for another reason — then the marginal
  cost of the portable option drops to nearly zero and it becomes the better default;
- the tailnet's control plane becomes unavailable often enough to hurt certificate renewal.

The migration is small and already sketched: point the certificate at the store or a proxy,
keep the same keys and policies, and remove the tailnet path. Nothing in the permission model
depends on Tailscale — that is worth stating plainly, because it means this decision is
reversible without touching the part that actually protects the data.

## What is *not* justified by TLS

Tailscale does not make the keys safer, does not add per-environment limits, and does not
replace retention. Those come from the S3 policies and lifecycle rules; the tunnel only decides
who may open a socket. Anyone who reads this page as "we are secure because of the VPN" has
read it wrong.
