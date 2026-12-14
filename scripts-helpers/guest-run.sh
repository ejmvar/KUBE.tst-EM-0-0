#!/usr/bin/env bash
set -euo pipefail

# Run one command inside the lab guest's checkout with a PATH that actually has the
# cluster tools. See scripts-helpers/README.md for when and why.
usage() {
    echo "Usage: VM_HOST=<address> bash scripts-helpers/guest-run.sh <command> [args...]" >&2
    echo "Example: VM_HOST=192.168.122.81 bash scripts-helpers/guest-run.sh bash scripts/k0s-storage.sh check-nfs" >&2
    exit 2
}
VM_HOST=${VM_HOST:-}
[[ -n $VM_HOST ]] || usage
[[ $# -gt 0 ]] || usage

VM_USER=${VM_USER:-$(id -un)}
GUEST_REPO=${GUEST_REPO:-em-lab}
VM_SSH_OPTS=${VM_SSH_OPTS:--o BatchMode=yes -o ConnectTimeout=10}
GUEST_SSH_KEY=${GUEST_SSH_KEY:-}

ssh_args=($VM_SSH_OPTS)
[[ -n $GUEST_SSH_KEY ]] && ssh_args+=(-i "$GUEST_SSH_KEY")

# ssh joins the remote command's arguments with spaces and lets the remote shell parse
# the result, so an argument that contains a space loses its boundary. The argv is
# therefore serialized before it travels: NUL-separated, base64 encoded, so it stays
# one space-free token.
payload=$(printf '%s\0' "$@" | base64 -w0)

# shellcheck disable=SC2086
ssh "${ssh_args[@]}" "$VM_USER@$VM_HOST" bash -s -- "$GUEST_REPO" "$payload" <<'REMOTE'
set -uo pipefail

repo=$1
payload=$2

# A non-interactive SSH command gets neither ~/.local/bin nor the mise shims, so
# kubectl, k0s and kind are all missing until both are added here.
export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"

mapfile -d '' -t argv < <(printf '%s' "$payload" | base64 -d)
[[ ${#argv[@]} -gt 0 ]] || { echo 'empty command' >&2; exit 2; }

cd "$HOME/$repo" || { echo "no checkout at ~/$repo" >&2; exit 1; }
exec "${argv[@]}"
REMOTE
