#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"
cd "$repo"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/rustfs.sh {state|install|serve|keys|retention|check|verify|console}

  state     Report the RustFS pod, its services and the per-environment keys.
  install   Create the data directory with the runtime owner, generate the root
            credentials if they do not exist, apply the pinned manifest, and wait for
            the pod to be Ready.
  serve     Point Tailscale Serve at the S3 ClusterIP so the workstation reaches it over
            HTTPS with the tailnet certificate. Run this on the node, once.
  keys      Create one bucket per environment, one write-only key per environment, and
            one supervisor key that can read every environment's bucket. Idempotent.
  retention Apply a per-environment object expiry and read it back to prove it took.
            Defaults: dev 3 days, test 7, qa 7, prod 30. Override with
            RUSTFS_RETENTION_DEV, _TEST, _QA, _PROD.
  check     Verify the pod is Ready, the S3 API refuses anonymous access, the buckets
            and keys exist, and each environment's key is still write-only. Read-only.
  verify    Same enforcement check as part of check, printed on its own.
  console   Open the RustFS console through a local port-forward. It is not exposed on
            the tailnet on purpose: the console has administrative rights.

Environments come from RUSTFS_ENVIRONMENTS, default "dev test qa prod".
TEXT
}

RUSTFS_NAMESPACE=${RUSTFS_NAMESPACE:-rustfs}
RUSTFS_MANIFEST=${RUSTFS_MANIFEST:-$repo/k0s/object-storage/rustfs.yaml}
# No NodePort: the S3 API is reachable only through Tailscale Serve.
RUSTFS_TAILNET_HOST=${RUSTFS_TAILNET_HOST:-lab-k0s.tailf9cefb.ts.net}
RUSTFS_S3=http://127.0.0.1:9000
# The container runs as this identity; the data directory must belong to it before the
# pod starts, because fsGroup does nothing on an NFS volume.
RUSTFS_UID=${RUSTFS_UID:-10001}
RUSTFS_WAIT=${RUSTFS_WAIT:-120}
RUSTFS_ENVIRONMENTS=${RUSTFS_ENVIRONMENTS:-"dev test qa prod"}
NFS_NAMESPACE=${NFS_NAMESPACE:-nfs-storage}
NFS_SERVER_NAME=nfs-server
# The admin plane is RustFS's own: /rustfs/admin/v3, not MinIO's /minio/admin/v3.
ADMIN=/rustfs/admin/v3

fail() {
    echo "$1" >&2
    return 1
}

nfs_server_ip() {
    kube -n "$NFS_NAMESPACE" get service "$NFS_SERVER_NAME" \
        -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true
}

rustfs_phase() {
    kube -n "$RUSTFS_NAMESPACE" get pods -l app=rustfs \
        -o jsonpath='{.items[0].status.phase}' 2>/dev/null || true
}

secret_value() {
    kube -n "$1" get secret "$2" -o jsonpath="{.data.$3}" 2>/dev/null | base64 -d || true
}

# admin_call runs one signed request from inside the RustFS pod. curl signs SigV4
# natively and ships in the image, so provisioning needs no client image, no download
# and nothing installed on the workstation.
#
# The remote script is single-quoted on purpose: nothing in it is expanded here, so no
# argument can be split, and the body travels as an environment value.
admin_call() {
    local method=$1 path=$2 body=${3:-} ctype=${4:-application/json}
    local ak sk
    ak=$(secret_value "$RUSTFS_NAMESPACE" rustfs-root access-key)
    sk=$(secret_value "$RUSTFS_NAMESPACE" rustfs-root secret-key)
    [[ -n $ak && -n $sk ]] ||
        { fail "no root credentials; run the install action first"; return 1; }

    kube -n "$RUSTFS_NAMESPACE" exec deployment/rustfs -- \
        env AK="$ak" SK="$sk" M="$method" P="$path" B="$body" CT="$ctype" sh -c '
            code=$(curl -s -o /tmp/admin.out -w "%{http_code}" \
                --aws-sigv4 aws:amz:us-east-1:s3 --user "$AK:$SK" \
                -X "$M" -H "Content-Type: $CT" \
                ${B:+--data-binary "$B"} "'"$RUSTFS_S3"'$P")
            printf "%s " "$code"
            head -c 300 /tmp/admin.out
        ' 2>/dev/null
}

# admin_status is the status code alone, for cases where the body is noise.
admin_status() {
    admin_call "$@" | awk '{print $1}'
}

bucket_ensure() {
    local name=$1 code
    code=$(admin_status PUT "/$name")
    case "$code" in
        200) echo "created bucket $name" ;;
        409) echo "bucket $name already exists" ;;
        *) fail "could not create bucket $name (status ${code:-none})"; return 1 ;;
    esac
}

user_ensure() {
    local ak=$1 sk=$2
    if [[ $(admin_status PUT "$ADMIN/add-user?accessKey=$ak" \
        "{\"secretKey\":\"$sk\",\"status\":\"enabled\"}") == 200 ]]; then
        return 0
    fi
    fail "could not create user $ak"
}

policy_ensure() {
    local name=$1 document=$2
    [[ $(admin_status PUT "$ADMIN/add-canned-policy?name=$name" "$document") == 200 ]] ||
        { fail "could not create policy $name"; return 1; }
}

policy_attach() {
    local name=$1 ak=$2
    [[ $(admin_status POST "$ADMIN/idp/builtin/policy/attach" \
        "{\"policies\":[\"$name\"],\"user\":\"$ak\"}") == 200 ]] ||
        { fail "could not attach $name to $ak"; return 1; }
}

bucket_for() { echo "em-$1"; }

writer_policy() {
    local bucket
    bucket=$(bucket_for "$1")
    cat <<JSON
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["s3:PutObject","s3:AbortMultipartUpload"],"Resource":["arn:aws:s3:::$bucket/*"]}]}
JSON
}

supervisor_policy() {
    cat <<'JSON'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["s3:GetObject"],"Resource":["arn:aws:s3:::em-*/*"]},{"Effect":"Allow","Action":["s3:ListBucket"],"Resource":["arn:aws:s3:::em-*"]}]}
JSON
}

# ensure_key writes a generated credential pair into a namespace Secret unless it is
# already there, and echoes the access key. The secret never reaches the repository.
ensure_key() {
    local ns=$1 name=$2 prefix=$3 ak sk
    ak=$(secret_value "$ns" "$name" access-key)
    if [[ -n $ak ]]; then
        echo "$ak"
        return 0
    fi
    kube create namespace "$ns" --dry-run=client -o yaml | kube apply -f - >/dev/null
    ak="$prefix-$(openssl rand -hex 6)"
    sk=$(openssl rand -hex 20)
    kube -n "$ns" create secret generic "$name" \
        --from-literal=access-key="$ak" --from-literal=secret-key="$sk" >/dev/null
    echo "$ak"
}

cmd_state() {
    local env
    echo "namespace: $RUSTFS_NAMESPACE"
    echo "pod: $(rustfs_phase || true)"
    echo "nfs server: $(nfs_server_ip || true)"
    kube -n "$RUSTFS_NAMESPACE" get service 2>/dev/null | sed 's/^/  /' || true
    for env in $RUSTFS_ENVIRONMENTS; do
        echo "  em-$env: key $(secret_value "$K0S_NAMESPACE_PREFIX$env" rustfs-env-key access-key || true)"
    done
    echo "  supervisor: key $(secret_value "$RUSTFS_NAMESPACE" rustfs-supervisor-key access-key || true)"
}

cmd_install() {
    local ip tmp
    require_cluster || return 1

    ip=$(nfs_server_ip)
    [[ -n $ip ]] ||
        { fail "no nfs-server Service in $NFS_NAMESPACE; run k0s:storage:install-nfs first"; return 1; }

    kube create namespace "$RUSTFS_NAMESPACE" --dry-run=client -o yaml |
        kube apply -f - >/dev/null

    # The directory has to exist, and belong to the runtime user, before the pod starts.
    # A dynamically provisioned directory is owned by root, which this container cannot
    # write to, and fsGroup cannot fix it on NFS.
    kube -n "$NFS_NAMESPACE" exec deployment/nfs-server -- \
        sh -c "mkdir -p /exports/rustfs && chown -R $RUSTFS_UID:$RUSTFS_UID /exports/rustfs" >/dev/null ||
        { fail "could not prepare /exports/rustfs for uid $RUSTFS_UID on the NFS server"; return 1; }
    echo "prepared /exports/rustfs owned by $RUSTFS_UID:$RUSTFS_UID"

    # Credentials are generated here and never written to the repository. The default
    # rustfsadmin:rustfsadmin pair the image accepts would be a published password.
    if kube -n "$RUSTFS_NAMESPACE" get secret rustfs-root >/dev/null 2>&1; then
        echo "root credentials already exist; left unchanged"
    else
        kube -n "$RUSTFS_NAMESPACE" create secret generic rustfs-root \
            --from-literal=access-key="rustfs-$(openssl rand -hex 6)" \
            --from-literal=secret-key="$(openssl rand -hex 20)" >/dev/null
        echo "generated root credentials in secret rustfs-root"
    fi

    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' RETURN
    sed "s|__NFS_SERVER__|$ip|g" "$RUSTFS_MANIFEST" >"$tmp/rustfs.yaml"
    if grep -Fq '__NFS_SERVER__' "$tmp/rustfs.yaml"; then
        fail "the manifest still carries the address placeholder after substitution"
        return 1
    fi
    kube apply -f "$tmp/rustfs.yaml" >/dev/null
    echo "applied RustFS in $RUSTFS_NAMESPACE"

    local waited=0
    while ((waited < RUSTFS_WAIT)); do
        if kube -n "$RUSTFS_NAMESPACE" wait --for=condition=Ready pod -l app=rustfs \
            --timeout=10s >/dev/null 2>&1; then
            echo "RustFS pod is Ready"
            echo "S3: https://$RUSTFS_TAILNET_HOST  (Tailscale Serve, tailnet only)"
            echo "expose it once: sudo tailscale serve --bg --https=443 http://127.0.0.1:9000"
            echo "next: make k0s-rustfs-keys"
            return 0
        fi
        sleep 3
        waited=$((waited + 3))
    done
    kube -n "$RUSTFS_NAMESPACE" get pods 2>/dev/null || true
    kube -n "$RUSTFS_NAMESPACE" describe pod -l app=rustfs 2>/dev/null |
        sed -n '/Events:/,$p' | tail -8 >&2 || true
    fail "RustFS did not become Ready within ${RUSTFS_WAIT}s"
}

# cmd_console opens the console through a port-forward instead of serving it.
#
# The console can create users, change policies and delete buckets. Publishing it would put an
# administrative interface on the same name as the S3 API, behind the same identity, and would
# need its own decision about who may reach it. A port-forward is enough for the occasional
# operator task and leaves no permanent surface: it exists while the command runs and dies with
# it.
cmd_console() {
    local port=${RUSTFS_CONSOLE_PORT:-9001}
    require_cluster || return 1

    cat >&2 <<TEXT
The console is deliberately not published. Two ways to reach it:

  port-forward (recommended)
      this command does it; the tunnel lives only while it runs
      then open http://127.0.0.1:$port
      sign in with the credentials in secret rustfs-root:
        kubectl -n $RUSTFS_NAMESPACE get secret rustfs-root -o jsonpath='{.data.access-key}' | base64 -d
        kubectl -n $RUSTFS_NAMESPACE get secret rustfs-root -o jsonpath='{.data.secret-key}' | base64 -d

  tailscale serve (only if you accept an admin UI on the tailnet)
      sudo tailscale serve --bg --https=9443 http://127.0.0.1:$port
      and then decide who may reach it, because the tailnet has no per-service ACL by default

TEXT
    echo "forwarding svc/rustfs $port:$port; press Ctrl-C to close it" >&2
    # exec, with the binary rather than the kube() helper: a shell function cannot be exec'd,
    # and exec here means Ctrl-C reaches kubectl instead of leaving an orphan tunnel.
    exec kubectl --kubeconfig "$K0S_KUBECONFIG" -n "$RUSTFS_NAMESPACE" \
        port-forward svc/rustfs "$port:$port"
}

# cmd_serve is the workstation's way in, and the reason no NodePort exists. Serve
# terminates TLS with the tailnet certificate; the store keeps answering plain HTTP on the
# ClusterIP, which is not reachable from outside the node.
cmd_serve() {
    local ip
    require_cluster || return 1
    command -v tailscale >/dev/null 2>&1 ||
        { fail "tailscale is not installed on this node; install it first"; return 1; }
    ip=$(kube -n "$RUSTFS_NAMESPACE" get service rustfs \
        -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)
    [[ -n $ip ]] ||
        { fail "no rustfs Service in $RUSTFS_NAMESPACE; run the install action first"; return 1; }

    sudo -n tailscale serve --bg --https=443 "http://$ip:9000" >/dev/null 2>&1 ||
        { fail "tailscale serve failed; is this node enrolled in the tailnet?"; return 1; }
    echo "serving https://$RUSTFS_TAILNET_HOST -> http://$ip:9000 (tailnet only)"
    echo "verify from the workstation: curl -s -o /dev/null -w '%{http_code}' https://$RUSTFS_TAILNET_HOST/"
}

cmd_keys() {
    local env ns ak
    require_cluster || return 1
    [[ $(rustfs_phase) == Running ]] ||
        { fail "RustFS is not Running; run the install action first"; return 1; }

    for env in $RUSTFS_ENVIRONMENTS; do
        bucket_ensure "$(bucket_for "$env")"
        ns=$K0S_NAMESPACE_PREFIX$env
        ak=$(ensure_key "$ns" rustfs-env-key "writer-$env")
        user_ensure "$ak" "$(secret_value "$ns" rustfs-env-key secret-key)"
        policy_ensure "writeonly-$env" "$(writer_policy "$env")"
        policy_attach "writeonly-$env" "$ak"
        echo "$ns: write-only key $ak on bucket $(bucket_for "$env")"
    done

    ak=$(ensure_key "$RUSTFS_NAMESPACE" rustfs-supervisor-key supervisor)
    user_ensure "$ak" "$(secret_value "$RUSTFS_NAMESPACE" rustfs-supervisor-key secret-key)"
    policy_ensure supervisor-read "$(supervisor_policy)"
    policy_attach supervisor-read "$ak"
    echo "$RUSTFS_NAMESPACE: supervisor key $ak can read every environment bucket"
    echo "keys provisioned for: $RUSTFS_ENVIRONMENTS"
}

# retention_days is the expiry window for one environment. The defaults are a starting
# point, not doctrine: the storage report's per-hour numbers are what should size them.
retention_days() {
    local env=$1 default var
    case $env in
        dev) default=3 ;;
        prod) default=30 ;;
        *) default=7 ;;
    esac
    var="RUSTFS_RETENTION_$(printf '%s' "$env" | tr '[:lower:]' '[:upper:]')"
    printf '%s' "${!var:-$default}"
}

cmd_retention() {
    local env bucket days ak sk applied rc=0
    require_cluster || return 1
    [[ $(rustfs_phase) == Running ]] ||
        { fail "RustFS is not Running; run the install action first"; return 1; }
    ak=$(secret_value "$RUSTFS_NAMESPACE" rustfs-root access-key)
    sk=$(secret_value "$RUSTFS_NAMESPACE" rustfs-root secret-key)

    for env in $RUSTFS_ENVIRONMENTS; do
        bucket=$(bucket_for "$env")
        days=$(retention_days "$env")
        if [[ $(admin_status PUT "/$bucket?lifecycle" \
            "<LifecycleConfiguration><Rule><ID>expire-${days}d</ID><Status>Enabled</Status><Filter><Prefix></Prefix></Filter><Expiration><Days>${days}</Days></Expiration></Rule></LifecycleConfiguration>" application/xml) != 200 ]]; then
            echo "$bucket: could not apply a ${days}-day expiry" >&2
            rc=1
            continue
        fi

        # Read it back: a lifecycle rule that the server accepted but did not store would
        # leave the export growing while the output claimed an expiry.
        applied=$(kube -n "$RUSTFS_NAMESPACE" exec deployment/rustfs -- \
            env AK="$ak" SK="$sk" B="$bucket" sh -c '
                curl -s --aws-sigv4 aws:amz:us-east-1:s3 --user "$AK:$SK" \
                    "http://127.0.0.1:9000/$B?lifecycle" | grep -o "<Days>[0-9]*" | head -1 | tr -cd "0-9"
            ' 2>/dev/null || true)
        if [[ $applied == "$days" ]]; then
            echo "$bucket: objects expire after $days days"
        else
            echo "$bucket: asked for $days days, the server reports ${applied:-nothing}" >&2
            rc=1
        fi
    done

    if ((rc == 0)); then
        echo "Retention applied. The storage report shows whether it is holding."
        return 0
    fi
    fail "retention check failed; see the lines above."
}

# probe_as runs one S3 request as a specific credential and prints the status code.
probe_as() {
    local ak=$1 sk=$2 method=$3 path=$4
    kube -n "$RUSTFS_NAMESPACE" exec deployment/rustfs -- \
        env AK="$ak" SK="$sk" M="$method" P="$path" sh -c '
            curl -s -o /dev/null -w "%{http_code}" \
                --aws-sigv4 aws:amz:us-east-1:s3 --user "$AK:$SK" \
                -X "$M" --data-binary "probe" "'"$RUSTFS_S3"'$P"
        ' 2>/dev/null
}

cmd_verify() {
    local rc=0 env ns ak sk bucket other put get listing
    [[ $(rustfs_phase) == Running ]] ||
        { fail "RustFS is not Running; run the install action first"; return 1; }

    for env in $RUSTFS_ENVIRONMENTS; do
        ns=$K0S_NAMESPACE_PREFIX$env
        bucket=$(bucket_for "$env")
        ak=$(secret_value "$ns" rustfs-env-key access-key)
        sk=$(secret_value "$ns" rustfs-env-key secret-key)
        if [[ -z $ak || -z $sk ]]; then
            echo "$ns: no write-only key; run the keys action" >&2
            rc=1
            continue
        fi
        put=$(probe_as "$ak" "$sk" PUT "/$bucket/probe-$$.txt")
        get=$(probe_as "$ak" "$sk" GET "/$bucket/probe-$$.txt")
        listing=$(probe_as "$ak" "$sk" GET "/$bucket")

        # Another environment's bucket, to prove the key is scoped to one.
        other=$(bucket_for "$(awk -v e="$env" '{for (i = 1; i <= NF; i++) if ($i != e) {print $i; exit}}' <<<"$RUSTFS_ENVIRONMENTS")")
        local cross
        cross=$(probe_as "$ak" "$sk" PUT "/$other/cross-$$.txt")

        # The writer key deliberately cannot delete, so the probe objects are removed with
        # the root credential. Without this, every verify run leaves two small objects
        # behind and the storage report slowly fills with them.
        admin_status DELETE "/$bucket/probe-$$.txt" >/dev/null || true
        admin_status DELETE "/$other/cross-$$.txt" >/dev/null || true

        if [[ $put == 200 && $get == 403 && $listing == 403 && $cross == 403 ]]; then
            echo "$env: write=$put read=$get list=$listing cross-bucket=$cross  write-only, scoped, enforced"
        else
            echo "$env: write=$put read=$get list=$listing cross-bucket=$cross  NOT enforced" >&2
            rc=1
        fi
    done

    if ((rc == 0)); then
        echo "Enforcement verified: every environment writes and cannot read or cross over."
        return 0
    fi
    fail "enforcement check failed; see the lines above."
}

cmd_check() {
    local rc=0 phase code
    phase=$(rustfs_phase)
    if [[ $phase == Running ]]; then
        echo "pod: Running"
    else
        echo "pod: ${phase:-absent}" >&2
        rc=1
    fi

    # Ask the S3 API for a bucket list without credentials. 403 is the useful answer: the
    # server is listening and refusing. A 200 would mean the store is open.
    code=$(kube -n "$RUSTFS_NAMESPACE" exec deployment/rustfs -- \
        sh -c "curl -s -o /dev/null -w '%{http_code}' $RUSTFS_S3/" 2>/dev/null || true)
    case "$code" in
        403) echo "S3 API: answering and refusing anonymous requests (403)" ;;
        200) echo "S3 API: answering but allowing anonymous access (200)" >&2; rc=1 ;;
        *) echo "S3 API: no usable answer (${code:-none})" >&2; rc=1 ;;
    esac

    if ((rc != 0)); then
        fail "RustFS check failed; see the lines above."
        return 1
    fi
    cmd_verify || rc=1
    if ((rc == 0)); then
        echo "RustFS check passed."
        return 0
    fi
    fail "RustFS check failed; see the lines above."
}

action=${1:-}
case "$action" in
    state) cmd_state ;;
    install) cmd_install ;;
    serve) cmd_serve ;;
    console) cmd_console ;;
    keys) cmd_keys ;;
    retention) cmd_retention ;;
    verify) cmd_verify ;;
    check) cmd_check ;;
    -h|--help) usage ;;
    *) usage; exit 2 ;;
esac
