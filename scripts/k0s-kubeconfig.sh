#!/usr/bin/env bash
set -euo pipefail

# Produce a kubeconfig usable from the workstation for the k0s guest.
#
# Why this exists: k0s writes /var/lib/k0s/pki/admin.conf with
# `server: https://localhost:6443`, which only resolves inside the guest. Copying it
# verbatim leaves kubectl on the host with no working cluster and, with no
# kubeconfig at all, kubectl falls back to http://localhost:8080 and fails with
# "connect: connection refused".
#
# The API listens on every interface, so rewriting the server to the guest address
# is enough. Nothing else in the file changes.

VM_HOST=${VM_HOST:-}
VM_USER=${VM_USER:-$(id -un)}
K0S_REMOTE_KUBECONFIG=${K0S_REMOTE_KUBECONFIG:-em-lab/.k0s/admin.conf}
OUT=${OUT:-${KUBECONFIG_OUT:-$HOME/.kube/em-k0s.conf}}
VM_SSH_OPTS=${VM_SSH_OPTS:--o BatchMode=yes -o ConnectTimeout=10}
FORCE=${FORCE:-no}

usage() {
    cat >&2 <<'TEXT'
Usage: VM_HOST=<guest address> bash scripts/k0s-kubeconfig.sh

Writes a kubeconfig whose server points at the guest, so kubectl works from the
workstation. Environment:
  VM_HOST                guest address, for example 192.168.122.81 (required)
  VM_USER                ssh user, defaults to the current user
  K0S_REMOTE_KUBECONFIG  path inside the guest, defaults to em-lab/.k0s/admin.conf
  OUT                    local target, defaults to $HOME/.kube/em-k0s.conf
  FORCE=yes              overwrite an existing OUT

Then: export KUBECONFIG=<OUT> and run kubectl get pvc -A
TEXT
}

[[ -n $VM_HOST ]] || { usage; exit 2; }
case $OUT in
    /*) ;;
    *) echo "OUT must be an absolute path: $OUT" >&2; exit 2 ;;
esac
if [[ -f $OUT && $FORCE != yes ]]; then
    echo "$OUT already exists; set FORCE=yes to replace it" >&2
    exit 1
fi

tmp=$(mktemp)
trap 'rm -f -- "$tmp"' EXIT

# shellcheck disable=SC2086
ssh $VM_SSH_OPTS "$VM_USER@$VM_HOST" "cat \"\$HOME/$K0S_REMOTE_KUBECONFIG\"" >"$tmp" ||
    { echo "could not read ~/$K0S_REMOTE_KUBECONFIG from $VM_USER@$VM_HOST" >&2; exit 1; }

grep -q 'server:' "$tmp" || { echo "the file read from the guest has no server entry" >&2; exit 1; }

# k0s writes localhost or 127.0.0.1; both are useless from the workstation.
# '#' as the delimiter: '|' is also the alternation operator in the pattern.
sed -i -E "s#server: https://(localhost|127\.0\.0\.1):#server: https://$VM_HOST:#" "$tmp"
if grep -qE 'server: https://(localhost|127\.0\.0\.1):' "$tmp"; then
    echo "the server entry still points at the guest loopback; refusing to install it" >&2
    exit 1
fi

mkdir -p "$(dirname -- "$OUT")"
install -m 0600 "$tmp" "$OUT"
echo "wrote $OUT"
echo "server: $(sed -n 's/^ *server: //p' "$OUT" | head -1)"

if command -v kubectl >/dev/null 2>&1; then
    if KUBECONFIG=$OUT kubectl --request-timeout=10s get nodes >/dev/null 2>&1; then
        echo "verified: kubectl reaches the cluster with this file"
    else
        echo "warning: kubectl could not reach the cluster with this file yet" >&2
    fi
else
    echo "kubectl is not on PATH; install it with 'mise install' to verify"
fi
