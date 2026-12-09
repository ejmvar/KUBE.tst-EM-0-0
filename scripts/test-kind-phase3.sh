#!/usr/bin/env bash
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
output=$(kubectl kustomize "$repo/phase3/overlays/demo")
grep -Fq 'namespace: em-demo' <<< "$output"
grep -Fq 'name: minihealth' <<< "$output"
grep -Fq 'name: joke-app' <<< "$output"
grep -Fq 'proxy_pass http://joke-app/' <<< "$output"
if grep -Fq 'em-tst-backend' <<< "$output"; then
    echo 'Demo must not route to the Phase 1 backend.' >&2
    exit 1
fi
echo 'Phase 3 demo manifest checks passed.'
for spec in test:em-tst:3 qa:em-qa:5; do
    IFS=: read -r environment namespace replicas <<< "$spec"
    rendered=$(kubectl kustomize "$repo/phase3/overlays/$environment")
    grep -Fq "namespace: $namespace" <<< "$rendered"
    [[ $(grep -c "  replicas: $replicas" <<< "$rendered") == 2 ]]
    grep -Fq 'proxy_pass http://joke-app/' <<< "$rendered"
done
echo 'Phase 3 test and QA manifest checks passed.'
gateway=$(kubectl kustomize "$repo/phase3/gateway")
grep -Fq 'controllerName: gateway.envoyproxy.io/gatewayclass-controller' <<< "$gateway"
grep -Fq 'kind: HTTPRoute' <<< "$gateway"
grep -Fq 'name: minihealth' <<< "$gateway"
grep -Fq 'type: ClusterIP' <<< "$gateway"
echo 'Phase 3 gateway manifest checks passed.'
for spec in test:em-tst qa:em-qa; do
    IFS=: read -r environment namespace <<< "$spec"
    gateway=$(kubectl kustomize "$repo/phase3/gateways/$environment")
    grep -Fq "namespace: $namespace" <<< "$gateway"
    grep -Fq "name: phase3-$environment" <<< "$gateway"
    grep -Fq 'gatewayClassName: phase3-demo' <<< "$gateway"
    grep -Fq 'name: minihealth' <<< "$gateway"
done
echo 'Phase 3 test and QA gateway manifest checks passed.'

# Every environment gets its own application and gateway port, and no
# application port collides with a gateway port.
map=$(awk '/^    (demo|test|qa)\) namespace=/ {
    app = ""; gw = "";
    for (i = 1; i <= NF; i++) {
        if ($i ~ /^default_app_port=/) { split($i, a, "="); app = a[2]; gsub(/;/, "", app) }
        if ($i ~ /^default_gateway_port=/) { split($i, b, "="); gw = b[2]; gsub(/;/, "", gw) }
    }
    if (app != "" && gw != "") print app, gw
}' "$repo/scripts/kind-phase3.sh")
[[ $(wc -l <<< "$map") == 3 ]] || { echo 'Expected one port pair per Phase 3 environment.' >&2; exit 1; }
for pair in $map; do
    if [[ ! $pair =~ ^[0-9]{1,5}$ ]] || (( 10#$pair < 1 || 10#$pair > 65535 )); then
        echo "Invalid port in the Phase 3 mapping: $pair" >&2
        exit 1
    fi
done
[[ $(tr ' ' '\n' <<< "$map" | sort -u | wc -l) == 6 ]] ||
    { echo 'Phase 3 ports must be unique across application and gateway.' >&2; exit 1; }
awk '{ if ($1 == $2) exit 1 }' <<< "$map" ||
    { echo 'A Phase 3 environment must not share its application and gateway port.' >&2; exit 1; }
grep -Fq 'PHASE3_PORT:-8084' "$repo/scripts/kind-phase3.sh" &&
    { echo 'The application forward must not fall back to a shared port.' >&2; exit 1; }
echo 'Phase 3 local port mapping checks passed.'
