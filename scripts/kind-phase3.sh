#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || ! $1 =~ ^(deploy|check|forward|teardown|gateway-install|gateway-deploy|gateway-check|gateway-forward|gateway-remove|serve-https|check-https)$ ]]; then
    echo 'Usage: bash scripts/kind-phase3.sh {deploy|check|forward|teardown|gateway-install|gateway-deploy|gateway-check|gateway-forward|gateway-remove|serve-https|check-https}' >&2
    exit 2
fi
PROJECT_ENV_FILE=${PROJECT_ENV_FILE:-env.test-0.base-back-front}
# shellcheck source=scripts/env-load.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/env-load.sh"
# shellcheck source=scripts/kind-common.sh
source "$repo/scripts/kind-common.sh"
environment=${PHASE3_ENV:-demo}
case "$environment" in
    demo) namespace=em-demo; expected_replicas=1; gateway_port=8086 ;;
    test) namespace=em-tst; expected_replicas=3; gateway_port=8087 ;;
    qa) namespace=em-qa; expected_replicas=5; gateway_port=8088 ;;
    *) echo 'PHASE3_ENV must be demo, test, or qa.' >&2; exit 2 ;;
esac
case "$1" in
    gateway-install|serve-https|check-https)
        [[ $environment == demo ]] || { echo 'The gateway proof is available only for demo.' >&2; exit 2; }
        ;;
esac
owned() {
    [[ $(k get namespace "$namespace" -o 'jsonpath={.metadata.labels.phase3\.kubernetes-lab\.io/managed}' 2>/dev/null) == "$environment" ]]
}
require_owned() {
    if ! owned; then
        echo "Namespace $namespace is not managed by Phase 3; refusing to modify it." >&2
        exit 1
    fi
}

case "$1" in
    deploy)
        k wait --for=condition=Ready nodes --all --timeout="$K_READY_WAIT"
        if k get namespace "$namespace" >/dev/null 2>&1; then
            require_owned
        else
            k create namespace "$namespace"
            k label namespace "$namespace" "phase3.kubernetes-lab.io/managed=$environment"
        fi
        backend=localhost/joke-app:0.1.1
        frontend=localhost/phase3-minihealth:0.1.0
        if ! "$engine" image inspect "$backend" >/dev/null 2>&1; then
            "$engine" build -t "$backend" "$repo/backend/src/backend"
        fi
        "$engine" build -t "$frontend" "$repo/front/minihealth"
        load_kind_image "$backend"
        load_kind_image "$frontend"
        require_node_image "$backend"
        require_node_image "$frontend"
        k apply -k "$repo/phase3/overlays/$environment"
        k -n "$namespace" rollout status deployment/joke-app --timeout="$K_ROLLOUT_WAIT"
        k -n "$namespace" rollout status deployment/minihealth --timeout="$K_ROLLOUT_WAIT"
        ;;
    check)
        require_owned
        for app in joke-app minihealth; do
            k -n "$namespace" rollout status "deployment/$app" --timeout="$K_ROLLOUT_WAIT"
            replicas=$(k -n "$namespace" get deployment "$app" -o 'jsonpath={.spec.replicas}')
            [[ $replicas == "$expected_replicas" ]] || {
                echo "$app has $replicas replicas, expected $expected_replicas" >&2; exit 1;
            }
        done
        get() { k -n "$namespace" exec deployment/minihealth -- wget -T 10 -qO- "http://minihealth$1"; }
        page=$(get /)
        health=$(get /api/health)
        hostname=$(get /api/health/hostname)
        joke=$(get /api/)
        [[ $page == *'<title>Minihealth</title>'* && $health == Ok &&
           $hostname =~ ^\(Served\ by:\ (joke-app-[a-z0-9-]+)\)$ &&
           $joke == *'(Served by: joke-app-'* ]] || {
            echo 'Demo frontend or backend returned an unexpected response.' >&2; exit 1;
        }
        pod=${BASH_REMATCH[1]}
        k -n "$namespace" get pods -l app=joke-app -o name | grep -Fx "pod/$pod"
        echo "$environment HTTP check passed: frontend and backend are in $namespace."
        ;;
    forward)
        require_owned
        exec kubectl --context "kind-$cluster" -n "$namespace" port-forward \
            --address 127.0.0.1 service/minihealth "${PHASE3_PORT:-8084}:80"
        ;;
    teardown)
        require_owned
        if k -n "$namespace" get gateway "phase3-$environment" -o name 2>/dev/null | grep -q .; then
            echo 'Remove the Phase 3 gateway before removing the application.' >&2
            exit 1
        fi
        k delete -k "$repo/phase3/overlays/$environment" --ignore-not-found
        echo "Phase 3 demo resources removed; namespace $namespace retained."
        ;;
    gateway-install)
        require_owned
        if k get gatewayclass phase3-demo >/dev/null 2>&1; then
            echo 'GatewayClass phase3-demo already exists; refusing to replace it.' >&2
            exit 1
        fi
        if helm --kube-context "kind-$cluster" status phase3-envoy -n envoy-gateway-system >/dev/null 2>&1; then
            echo 'The phase3-envoy Helm release already exists; refusing to replace it.' >&2
            exit 1
        fi
        if k get crd envoyproxies.gateway.envoyproxy.io >/dev/null 2>&1; then
            echo 'Envoy Gateway CRDs already exist; inspect ownership before proceeding.' >&2
            exit 1
        fi
        helm template phase3-envoy-crds oci://docker.io/envoyproxy/gateway-crds-helm \
            --version v1.10.0 --set crds.gatewayAPI.enabled=false \
            --set crds.envoyGateway.enabled=true | k apply --server-side -f -
        helm --kube-context "kind-$cluster" install phase3-envoy \
            oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 \
            -n envoy-gateway-system --create-namespace --set crds.enabled=false
        k -n envoy-gateway-system rollout status deployment/envoy-gateway --timeout=180s
        k apply -k "$repo/phase3/gateway"
        k -n "$namespace" wait gateway/phase3-demo --for=condition=Programmed --timeout=180s
        ;;
    gateway-check)
        require_owned
        k -n "$namespace" wait "gateway/phase3-$environment" --for=condition=Programmed --timeout=30s
        accepted=$(k -n "$namespace" get httproute "phase3-$environment" \
            -o 'jsonpath={.status.parents[0].conditions[?(@.type=="Accepted")].status}')
        [[ $accepted == True ]] || { echo 'HTTPRoute is not accepted.' >&2; exit 1; }
        address=$(k -n "$namespace" get gateway "phase3-$environment" -o 'jsonpath={.status.addresses[0].value}')
        [[ -n $address ]] || { echo 'Gateway has no address.' >&2; exit 1; }
        gateway_get() { k -n "$namespace" exec deployment/minihealth -- wget -T 10 -qO- "http://$address$1"; }
        page=$(gateway_get /)
        health=$(gateway_get /api/health)
        hostname=$(gateway_get /api/health/hostname)
        joke=$(gateway_get /api/)
        [[ $page == *'<title>Minihealth</title>'* && $health == Ok &&
           $hostname =~ ^\(Served\ by:\ (joke-app-[a-z0-9-]+)\)$ &&
           $joke == *'(Served by: joke-app-'*')'* ]] || {
            echo 'Gateway returned an unexpected response.' >&2; exit 1;
        }
        pod=${BASH_REMATCH[1]}
        k -n "$namespace" get pods -l app=joke-app -o name | grep -Fx "pod/$pod"
        echo 'Gateway check passed: frontend and all three backend routes.'
        ;;
    gateway-deploy)
        require_owned
        [[ $environment != demo ]] || {
            echo 'Use gateway-install for the demo gateway.' >&2; exit 2;
        }
        if k -n "$namespace" get gateway "phase3-$environment" >/dev/null 2>&1; then
            echo "Gateway phase3-$environment already exists; refusing to replace it." >&2
            exit 1
        fi
        k apply -k "$repo/phase3/gateways/$environment"
        k -n "$namespace" wait "gateway/phase3-$environment" --for=condition=Programmed --timeout=180s
        ;;
    gateway-forward)
        require_owned
        service=$(k -n envoy-gateway-system get service \
            -l "gateway.envoyproxy.io/owning-gateway-name=phase3-$environment,gateway.envoyproxy.io/owning-gateway-namespace=$namespace" \
            -o 'jsonpath={range .items[*]}{.metadata.name}{"\n"}{end}')
        [[ -n $service ]] || { echo 'Envoy Gateway Service not found.' >&2; exit 1; }
        [[ $service != *$'\n'* ]] || { echo 'Multiple Envoy Gateway Services found.' >&2; exit 1; }
        exec kubectl --context "kind-$cluster" -n envoy-gateway-system port-forward \
            --address 127.0.0.1 "service/$service" "${PHASE3_GATEWAY_PORT:-$gateway_port}:80"
        ;;
    gateway-remove)
        require_owned
        if [[ $environment == demo ]]; then
            for other in em-tst em-qa; do
                if [[ -n $(k -n "$other" get gateways -o name --ignore-not-found 2>/dev/null) ]]; then
                    echo 'Remove test and QA gateways before removing their shared GatewayClass.' >&2
                    exit 1
                fi
            done
            k delete -k "$repo/phase3/gateway" --ignore-not-found
        else
            k delete -k "$repo/phase3/gateways/$environment" --ignore-not-found
        fi
        echo 'Gateway resources removed; Envoy controller and all CRDs retained.'
        ;;
    serve-https)
        status=$(tailscale serve status --json)
        if [[ ! $status =~ ^[[:space:]]*\{[[:space:]]*\}[[:space:]]*$ ]]; then
            echo 'Tailscale Serve is already configured; refusing to replace any route.' >&2
            exit 1
        fi
        export PHASE1_PORT=${PHASE3_GATEWAY_PORT:-8086}
        export PHASE2_HTTPS_PORT=${PHASE3_HTTPS_PORT:-8443}
        exec bash "$repo/scripts/kind-phase2.sh" serve-https
        ;;
    check-https)
        export PHASE2_HTTPS_PORT=${PHASE3_HTTPS_PORT:-8443}
        exec bash "$repo/scripts/kind-phase2.sh" check-https
        ;;
esac
