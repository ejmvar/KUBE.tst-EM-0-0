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
