# Helper scripts

Small, single-purpose tools for working on this repository. The constitution
requires these to be stored here rather than written inline in a terminal: quoting
mistakes inside one-liners have caused real defects here, and a stored script can be
read and reviewed once instead of re-derived every time.

Each entry says where it is used, when to reach for it, why it exists, and what a
correct run prints.

---

## `fetch-pinned.sh`

**Usage:** `bash scripts-helpers/fetch-pinned.sh <url> <sha256> <destination>`

**Where used:** `scripts/k0s-storage.sh` (both the local-path and the NFS
provisioner), and anywhere a download must be trusted before it is applied.

**When:** whenever a manifest or a binary comes from the network and its content
matters. Never apply a downloaded manifest without this.

**Why:** a URL is not a version. Pinning a URL and a digest makes "the file changed"
a loud failure instead of a silent behaviour change. Common pattern in this
repository: pin the k0s binary, the local-path provisioner, and the NFS provisioner.

**Expected output:**

```
verified /tmp/x/rbac.yaml (2dede3c323ce3697584de3db72c10fb2dc120e93a7c509df762a20b068f861d8)
```

**Exit codes:** `0` verified; `1` download failed or digest mismatch; `2` usage.

**To pin a new file:** `bash scripts-helpers/sha256-file.sh <file>` prints the digest
to paste into the workflow's default variable.

---

## `sha256-file.sh`

**Usage:** `bash scripts-helpers/sha256-file.sh <file>` or `... -` for stdin

**Where used:** while pinning manifests, and by anyone adding a new pinned download.

**When:** you need the digest of exactly what a file contains, including whether it
ends with a newline.

**Why:** `printf '%s' x | sha256sum` and `printf '%s\n' x | sha256sum` produce
different digests. That difference broke a test fixture here once. This helper reads
the file as bytes and prints only the digest, so the same input always gives the same
answer.

**Expected output:** a single lowercase hex digest, nothing else.

---

## `guest-kubectl.sh`

**Usage:** `VM_HOST=<guest address> bash scripts-helpers/guest-kubectl.sh <kubectl args...>`

**Where used:** inspecting the lab cluster from the workstation when a runbook step
would otherwise need an interactive `ssh`.

**When:** you want one or two `kubectl` answers without opening a session. For
anything longer, use `make k0s-status-remote` or the guest itself.

**Why:** two traps live in the naive version. An SSH command runs a non-interactive
shell, so `mise` in `$HOME/.local/bin` is not on `PATH`; and the guest kubeconfig
points at `localhost`, which does not resolve from the workstation.

**Expected output:** exactly what `kubectl` prints, with the guest's exit status.

**Exit codes:** passes through `kubectl`'s status; `2` when `VM_HOST` is missing.

---

## `check-runner-parity.sh`

**Usage:** `bash scripts-helpers/check-runner-parity.sh`

**Where used:** before committing a change that touches `Makefile`, `justfile`, or
`mise/tasks/*.toml`.

**When:** you added or renamed a workflow action, or resolved a merge in those files.

**Why:** a duplicated target is valid Make and Just syntax and only warns, so a merge
that inserted a block twice looks healthy. This check fails on duplicates and prints
the per-family count so a missing entry is visible next to the others.

**Expected output:**

```
k0s  make=27 just=27 mise=27
vm   make=11 just=11 mise=11
boot make=7  just=7  mise=7
no duplicate targets
```

**Exit codes:** `0` consistent; `1` duplicate target or count mismatch.
