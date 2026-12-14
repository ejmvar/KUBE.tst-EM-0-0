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

# A stand-in ssh records the arguments and the script sent on stdin.
cat >"$scratch/bin/ssh" <<'STUB'
#!/usr/bin/env bash
printf 'ssh %s\n' "$*" >>"$CALLS"
cat >>"$CALLS"
exit "${STUB_SSH_EXIT:-0}"
STUB
chmod +x "$scratch/bin/ssh"
run() { bash "$repo/scripts/k0s-status-remote.sh" "$@"; }

# 1. Without VM_HOST it prints usage and changes nothing.
if run >"$scratch/out" 2>&1; then
    echo 'the script must refuse to run without VM_HOST' >&2
    exit 1
fi
grep -Fq 'set VM_HOST' "$scratch/out"
test ! -s "$CALLS"
cases=$((cases + 1))

# 2. An unknown section is refused before contacting anything.
if VM_HOST=127.0.0.1 run nonsense >"$scratch/out" 2>&1; then
    echo 'an unknown section must be refused' >&2
    exit 1
fi
test ! -s "$CALLS"
cases=$((cases + 1))

# 3. It exports the path mise needs, because a non-interactive shell lacks it.
VM_HOST=127.0.0.1 run host >/dev/null
grep -Fq 'export PATH="$HOME/.local/bin:$PATH"' "$CALLS"
grep -Fq 'command -v mise' "$CALLS"
cases=$((cases + 1))

# 4. It only sends read commands: no apply, delete, create, patch, or scale.
if grep -Eq 'kubectl[^|]* (apply|delete|create|patch|scale|edit|replace|exec|rollout) ' "$CALLS"; then
    echo 'the script must not send a write command' >&2
    exit 1
fi
if grep -Eq 'k0s (install|reset|stop|start)' "$CALLS"; then
    echo 'the script must not control the k0s service' >&2
    exit 1
fi
cases=$((cases + 1))

# 5. The address and the user reach the ssh command line.
VM_HOST=10.0.0.9 VM_USER=labbot run node >/dev/null
grep -Fq 'labbot@10.0.0.9' "$CALLS"
cases=$((cases + 1))

# 6. A failing ssh fails the script.
if STUB_SSH_EXIT=255 VM_HOST=127.0.0.1 run host >/dev/null 2>&1; then
    echo 'a failing ssh must fail the script' >&2
    exit 1
fi
cases=$((cases + 1))

# 7. A single-quoted VM_REPO is refused instead of breaking the remote command.
if VM_REPO="o'neil" VM_HOST=127.0.0.1 run host >"$scratch/out" 2>&1; then
    echo 'a quoted repo path must be refused' >&2
    exit 1
fi
grep -Fq "may not contain a single quote" "$scratch/out"
cases=$((cases + 1))

echo "$cases remote status cases passed"
