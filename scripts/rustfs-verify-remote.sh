#!/usr/bin/env bash
set -euo pipefail

# Verify the object store's permission model from outside the cluster.
#
# This script deliberately knows nothing about Kubernetes. It needs an endpoint and two
# credentials, so the same checks run from a workstation, from CI, or from a container —
# and a verifier that needs cluster access would be testing the code path that has it,
# not the endpoint that protects the data.
#
# Environment:
#   RUSTFS_ENDPOINT        https://lab-k0s.<tailnet>.ts.net
#   RUSTFS_ENV             environment whose writer key is under test (default: dev)
#   RUSTFS_WRITER_AK/_SK   the write-only credential for that environment
#   RUSTFS_CLEANUP_AK/_SK  a credential that may delete, for removing the probe objects
#                          (the writer cannot delete, by design)
#
# Exit codes: 0 every rule held; 1 a rule was violated; 2 usage or missing input.

usage() {
    cat >&2 <<'TEXT'
Usage: RUSTFS_ENDPOINT=... RUSTFS_WRITER_AK=... RUSTFS_WRITER_SK=... \
       RUSTFS_CLEANUP_AK=... RUSTFS_CLEANUP_SK=... \
       bash scripts/rustfs-verify-remote.sh [environment]

Checks that an environment's key can write into its own bucket and cannot read, list, or
write anywhere else. Read-and-write only applies to the probe object, which is removed
afterwards with the cleanup credential.
TEXT
    exit 2
}

endpoint=${RUSTFS_ENDPOINT:-}
[[ -n $endpoint ]] || { echo 'RUSTFS_ENDPOINT is required' >&2; usage; }
env_name=${1:-${RUSTFS_ENV:-dev}}
writer_ak=${RUSTFS_WRITER_AK:-}
writer_sk=${RUSTFS_WRITER_SK:-}
cleanup_ak=${RUSTFS_CLEANUP_AK:-}
cleanup_sk=${RUSTFS_CLEANUP_SK:-}
[[ -n $writer_ak && -n $writer_sk ]] || { echo 'RUSTFS_WRITER_AK and RUSTFS_WRITER_SK are required' >&2; usage; }

bucket="em-$env_name"
other="em-qa"
[[ $env_name == qa ]] && other="em-dev"
probe="probe-remote-$$.txt"
sign=(--aws-sigv4 aws:amz:us-east-1:s3 --silent --show-error --max-time 20)

# status runs one signed request and prints only the status code.
status() {
    local ak=$1 sk=$2 method=$3 path=$4 body=${5:-}
    if [[ -n $body ]]; then
        curl "${sign[@]}" --user "$ak:$sk" -X "$method" --data-binary "$body" \
            -o /dev/null -w '%{http_code}' "$endpoint$path"
    else
        curl "${sign[@]}" --user "$ak:$sk" -X "$method" \
            -o /dev/null -w '%{http_code}' "$endpoint$path"
    fi
}

echo "endpoint: $endpoint"
echo "environment under test: $env_name (bucket $bucket)"

failed=0
check() {
    local name=$1 expected=$2 actual=$3
    if [[ $actual == "$expected" ]]; then
        echo "  ok   $name: $actual"
    else
        echo "  FAIL $name: expected $expected, got $actual" >&2
        failed=1
    fi
}

write=$(status "$writer_ak" "$writer_sk" PUT "/$bucket/$probe" 'probe')
check 'write into its own bucket' 200 "$write"
read_back=$(status "$writer_ak" "$writer_sk" GET "/$bucket/$probe")
check 'read its own object' 403 "$read_back"
list=$(status "$writer_ak" "$writer_sk" GET "/$bucket")
check 'list its own bucket' 403 "$list"
cross=$(status "$writer_ak" "$writer_sk" PUT "/$other/$probe" 'cross')
check "write into $other" 403 "$cross"

if [[ -n $cleanup_ak && -n $cleanup_sk ]]; then
    # The writer cannot delete by design, so cleanup uses a credential that may.
    for b in "$bucket" "$other"; do
        status "$cleanup_ak" "$cleanup_sk" DELETE "/$b/$probe" >/dev/null || true
    done
    echo '  note probe objects removed'
else
    echo '  warn no cleanup credential: the probe object is left behind' >&2
fi

if ((failed == 0)); then
    echo "Permission model holds for $env_name."
    exit 0
fi
echo "Permission model is broken for $env_name; see the FAIL lines." >&2
exit 1
