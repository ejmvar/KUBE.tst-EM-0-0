#!/usr/bin/env bash
set -euo pipefail

# Read-only status of the k0s lab cluster, gathered over SSH from the workstation.
#
# Why this exists: the Makefile recipes call `mise run ...`, and an SSH command runs
# a non-interactive shell that never reads the login profile, so `mise` is not on
# PATH and every `make` target fails with "mise: No such file or directory". This
# script exports the path itself and talks to kubectl through mise.

VM_HOST=${VM_HOST:-}
VM_USER=${VM_USER:-$(id -un)}
VM_REPO=${VM_REPO:-em-lab}
VM_SSH_OPTS=${VM_SSH_OPTS:--o BatchMode=yes -o ConnectTimeout=10}
SECTION=${1:-all}

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/k0s-status-remote.sh [section]

Sections: all (default), host, k0s, node, namespaces, workloads, services,
          endpoints, storage, events

Target: set VM_HOST to the guest address, for example
  VM_HOST=192.168.122.81 bash scripts/k0s-status-remote.sh
  make vm-ip                      # prints the address
It never changes the cluster: only read commands are sent.
TEXT
}

[[ -n $VM_HOST ]] || { usage; exit 2; }
case $VM_REPO in
    *\'*) echo "VM_REPO may not contain a single quote" >&2; exit 2 ;;
esac
case $SECTION in
    all | host | k0s | node | namespaces | workloads | services | endpoints | storage | events) ;;
    *) usage; exit 2 ;;
esac

# shellcheck disable=SC2086
ssh $VM_SSH_OPTS "$VM_USER@$VM_HOST" "bash -s -- '$VM_REPO' '$SECTION'" <<'REMOTE'
set -uo pipefail
repo_path=$1
section=$2

# A non-interactive SSH shell has no ~/.local/bin; mise lives there.
export PATH="$HOME/.local/bin:$PATH"
command -v mise >/dev/null 2>&1 || { echo "mise is not installed for this account" >&2; exit 1; }
cd "$HOME/$repo_path" 2>/dev/null || { echo "no repository at ~/$repo_path" >&2; exit 1; }
[[ -f .k0s/admin.conf ]] || { echo "no kubeconfig at ~/$repo_path/.k0s/admin.conf; run k0s:cluster:up" >&2; exit 1; }

k() { mise exec -- kubectl --kubeconfig .k0s/admin.conf "$@"; }
head_section() {
    case $section in
        all | "$1") return 0 ;;
        *) return 1 ;;
    esac
}

if head_section host; then
    echo "=== host ==="
    hostname
    uptime -p 2>/dev/null || true
    echo "k0s service: $(systemctl is-active k0scontroller 2>/dev/null || echo unknown) / $(systemctl is-enabled k0scontroller 2>/dev/null || echo unknown)"
fi

if head_section k0s; then
    echo "=== k0s ==="
    sudo -n .k0s/bin/k0s status 2>&1 | sed 's/^/  /' || echo "  needs non-interactive sudo"
fi

if head_section node; then
    echo "=== node ==="
    k get nodes -o wide || exit 1
fi

if head_section namespaces; then
    echo "=== namespaces ==="
    k get namespaces
fi

if head_section workloads; then
    echo "=== deployments ==="
    k get deployments -A
    echo "=== pods ==="
    k get pods -A -o wide
    echo "=== restart reasons for the lab pods ==="
    k get pods -A -l app=joke-app \
        -o jsonpath='{range .items[*]}{.metadata.namespace}{"/"}{.metadata.name}{"\t"}{.status.containerStatuses[0].restartCount}{"\t"}{.status.containerStatuses[0].lastState.terminated.reason}{"\n"}{end}' || true
fi

if head_section services; then
    echo "=== services ==="
    k get services -A
fi

if head_section endpoints; then
    echo "=== endpointslices ==="
    k get endpointslices -A
fi

if head_section storage; then
    echo "=== storageclasses ==="
    k get storageclasses || true
fi

if head_section events; then
    echo "=== recent events ==="
    k get events -A --sort-by=.lastTimestamp 2>/dev/null | tail -15 || true
fi
REMOTE
