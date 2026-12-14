#!/usr/bin/env bash
set -euo pipefail

# Run kubectl against the lab guest from the workstation.
# Two traps it removes: an SSH command has no ~/.local/bin on PATH, and the guest
# kubeconfig points at localhost.
usage() { echo "Usage: VM_HOST=<address> bash scripts-helpers/guest-kubectl.sh <kubectl args...>" >&2; exit 2; }
VM_HOST=${VM_HOST:-}
[[ -n $VM_HOST ]] || usage
[[ $# -gt 0 ]] || usage

VM_USER=${VM_USER:-$(id -un)}
K0S_REMOTE_KUBECONFIG=${K0S_REMOTE_KUBECONFIG:-em-lab/.k0s/admin.conf}
VM_SSH_OPTS=${VM_SSH_OPTS:--o BatchMode=yes -o ConnectTimeout=10}

# The arguments are passed as positional parameters, so nothing is re-quoted into a
# single string and no flag can be swallowed.
# shellcheck disable=SC2086
ssh $VM_SSH_OPTS "$VM_USER@$VM_HOST" bash -s -- "$K0S_REMOTE_KUBECONFIG" "$@" <<'REMOTE'
set -uo pipefail
remote_kubeconfig=$1
shift
export PATH="$HOME/.local/bin:$PATH"
cd "$HOME" || exit 1
exec mise exec -- kubectl --kubeconfig "$HOME/$remote_kubeconfig" "$@"
REMOTE
