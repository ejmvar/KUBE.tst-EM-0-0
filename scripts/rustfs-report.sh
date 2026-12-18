#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/k0s-common.sh
source "$repo/scripts/k0s-common.sh"
cd "$repo"

usage() {
    cat >&2 <<'TEXT'
Usage: bash scripts/rustfs-report.sh

Read-only. Reports, per environment: objects, bytes stored, and bytes added in the last
hour, day and week, plus the average per hour over the last day. Then reports how full the
shared NFS export is, because that capacity is shared by every environment.

The growth columns come from the objects' own LastModified timestamps, so the report needs
no history and no previous run to compare against.
TEXT
}

RUSTFS_NAMESPACE=${RUSTFS_NAMESPACE:-rustfs}
RUSTFS_ENVIRONMENTS=${RUSTFS_ENVIRONMENTS:-"dev test qa prod"}
NFS_NAMESPACE=${NFS_NAMESPACE:-nfs-storage}

fail() {
    echo "$1" >&2
    return 1
}

secret_value() {
    kube -n "$1" get secret "$2" -o jsonpath="{.data.$3}" 2>/dev/null | base64 -d || true
}

human() {
    local bytes=$1
    if ((bytes < 1024)); then
        echo "${bytes} B"
    elif ((bytes < 1048576)); then
        echo "$((bytes / 1024)) KiB"
    elif ((bytes < 1073741824)); then
        echo "$((bytes / 1048576)) MiB"
    else
        echo "$((bytes / 1073741824)) GiB"
    fi
}

# bucket_summary prints "objects bytes last_hour last_day last_week" for one bucket.
#
# The windows compare ISO-8601 prefixes as strings: a timestamp is ordered text, so
# `ts >= "2026-12-14T22:00:00"` is a valid interval test and needs no date arithmetic
# inside the container, whose awk has no mktime.
bucket_summary() {
    local bucket=$1 ak sk t1h t1d t7d
    ak=$(secret_value "$RUSTFS_NAMESPACE" rustfs-supervisor-key access-key)
    sk=$(secret_value "$RUSTFS_NAMESPACE" rustfs-supervisor-key secret-key)
    if [[ -z $ak || -z $sk ]]; then
        fail "no supervisor key in $RUSTFS_NAMESPACE; run the keys action first"
        return 1
    fi
    t1h=$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%S)
    t1d=$(date -u -d '-1 day' +%Y-%m-%dT%H:%M:%S)
    t7d=$(date -u -d '-7 days' +%Y-%m-%dT%H:%M:%S)

    kube -n "$RUSTFS_NAMESPACE" exec deployment/rustfs -- \
        env AK="$ak" SK="$sk" B="$bucket" T1H="$t1h" T1D="$t1d" T7D="$t7d" sh -c '
            curl -s --aws-sigv4 aws:amz:us-east-1:s3 --user "$AK:$SK" \
                "http://127.0.0.1:9000/$B?list-type=2" |
            awk -v t1h="$T1H" -v t1d="$T1D" -v t7d="$T7D" -v C=0 "
                /<LastModified>/ { ts = \$0; sub(/.*<LastModified>/, \"\", ts); sub(/<.*/, \"\", ts) }
                /<Size>/ {
                    v = \$0; sub(/.*<Size>/, \"\", v); sub(/<.*/, \"\", v); size = v + 0
                    objects++; total += size
                    if (ts >= t1h) hour += size
                    if (ts >= t1d) day += size
                    if (ts >= t7d) week += size
                }
                END { printf \"%d %d %d %d %d\n\", objects + 0, total + 0, hour + 0, day + 0, week + 0 }
            "
        ' 2>/dev/null
}

export_usage() {
    kube -n "$NFS_NAMESPACE" exec deployment/nfs-server -- \
        df -B1 /exports 2>/dev/null | awk 'NR == 2 {print $2, $3, $4}'
}

main() {
    local env bucket line objects bytes hour day week total_bytes=0
    local export_total=0 export_used=0 export_free=0
    require_cluster || return 1

    printf '%-8s %8s %10s %10s %10s %10s %10s\n' \
        environment objects used last-1h last-24h last-7d per-hour-24h
    for env in $RUSTFS_ENVIRONMENTS; do
        bucket="em-$env"
        line=$(bucket_summary "$bucket") || return 1
        read -r objects bytes hour day week <<<"$line"
        total_bytes=$((total_bytes + bytes))
        printf '%-8s %8s %10s %10s %10s %10s %10s\n' \
            "$env" "$objects" "$(human "$bytes")" "$(human "$hour")" \
            "$(human "$day")" "$(human "$week")" "$(human $((day / 24)))"
    done
    echo "total stored: $(human "$total_bytes")"

    read -r export_total export_used export_free <<<"$(export_usage || true)"
    if [[ -n ${export_total:-} && ${export_total:-0} -gt 0 ]]; then
        echo "shared export: $(human "$export_used") used, $(human "$export_free") free of $(human "$export_total")"
        if ((used_pct = export_used * 100 / export_total)); then
            echo "shared export is ${used_pct}% full; every environment shares this capacity"
        fi
    else
        echo "shared export: capacity unavailable (nfs-server not reachable)" >&2
    fi
    echo "growth is measured from object timestamps, so this report needs no history"
}

main
