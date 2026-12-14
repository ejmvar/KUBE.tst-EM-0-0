#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export CALLS="$scratch/calls"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin"
: >"$CALLS"
cases=0

cat >"$scratch/bin/ssh" <<'STUB'
#!/usr/bin/env bash
printf 'ssh %s\n' "$*" >>"$CALLS"
cat <<'KC'
apiVersion: v1
kind: Config
clusters:
- cluster:
    server: https://localhost:6443
  name: k0s
KC
STUB
cat >"$scratch/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
exit "${STUB_KUBECTL_EXIT:-0}"
STUB
chmod +x "$scratch/bin/"*
run() { bash "$repo/scripts/k0s-kubeconfig.sh"; }

# 1. Without VM_HOST it prints usage and contacts nothing.
if run >"$scratch/out" 2>&1; then
    echo 'the script must refuse without VM_HOST' >&2; exit 1
fi
grep -Fq 'VM_HOST=<guest address>' "$scratch/out"
test ! -s "$CALLS"
cases=$((cases + 1))

# 2. The server entry is rewritten to the guest address and the file is 0600.
OUT="$scratch/out.conf" VM_HOST=10.0.0.5 run >"$scratch/o"
grep -Fq 'server: https://10.0.0.5:6443' "$scratch/out.conf"
test "$(stat -c %a "$scratch/out.conf")" = 600
grep -Fq 'verified: kubectl reaches the cluster' "$scratch/o"
cases=$((cases + 1))

# 3. An existing file is not overwritten without FORCE=yes.
if OUT="$scratch/out.conf" VM_HOST=10.0.0.5 run >"$scratch/o" 2>&1; then
    echo 'the script must refuse to overwrite' >&2; exit 1
fi
grep -Fq 'set FORCE=yes to replace it' "$scratch/o"
cases=$((cases + 1))

# 4. FORCE=yes replaces it.
OUT="$scratch/out.conf" FORCE=yes VM_HOST=10.0.0.9 run >/dev/null
grep -Fq 'server: https://10.0.0.9:6443' "$scratch/out.conf"
cases=$((cases + 1))

# 5. A relative OUT is refused, because the kubeconfig must be absolute.
if OUT=relative.conf VM_HOST=10.0.0.5 run >"$scratch/o" 2>&1; then
    echo 'a relative OUT must be refused' >&2; exit 1
fi
grep -Fq 'OUT must be an absolute path' "$scratch/o"
cases=$((cases + 1))

# 6. A failed fetch fails the script and leaves no file behind.
cat >"$scratch/bin/ssh" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
chmod +x "$scratch/bin/ssh"
rm -f "$scratch/fresh.conf"
if OUT="$scratch/fresh.conf" VM_HOST=10.0.0.5 run >"$scratch/o" 2>&1; then
    echo 'a failed ssh must fail the script' >&2; exit 1
fi
test ! -f "$scratch/fresh.conf"
cases=$((cases + 1))

# 7. A kubeconfig whose server is still loopback is refused instead of installed.
cat >"$scratch/bin/ssh" <<'STUB'
#!/usr/bin/env bash
cat <<'KC'
clusters:
- cluster:
    server: https://127.0.0.1:6443
KC
STUB
chmod +x "$scratch/bin/ssh"
cat >"$scratch/bin/sed" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$scratch/bin/sed"
rm -f "$scratch/loop.conf"
if OUT="$scratch/loop.conf" VM_HOST=10.0.0.5 run >"$scratch/o" 2>&1; then
    echo 'a still-loopback server must be refused' >&2; exit 1
fi
grep -Fq 'refusing to install it' "$scratch/o"
test ! -f "$scratch/loop.conf"
cases=$((cases + 1))

echo "$cases kubeconfig cases passed"
