#!/usr/bin/env bash
set -euo pipefail
cat <<'EOF'
Objective: Run the same application release in three isolated environments and
prove that each one is reached through its own gateway, not through a shared
Phase 1 backend.

1. Prove the manifests without touching a cluster.
   Run: make kind-phase3-test
   Success: four manifest blocks and the port mapping pass.
   Failure: Inspect the failing kustomize overlay or the port table.

2. Deploy the demo environment.
   Run: PHASE3_ENV=demo make kind-phase3-deploy
   Success: The rollout completes and em-demo holds one replica of each app.
   Failure: The namespace may be owned by another phase; the script refuses to
   modify a namespace it does not own.

3. Install Envoy Gateway and the demo gateway. Demo only.
   Run: make kind-phase3-gateway-install
   Success: GatewayClass phase3-demo is Programmed and the gateway reports one
   address.
   Failure: An existing Helm release, CRD, or GatewayClass stops the install so
   nothing is replaced by accident. Inspect ownership before removing anything.

4. Deploy the test and QA environments, then their gateways.
   Run: PHASE3_ENV=test make kind-phase3-deploy
        PHASE3_ENV=qa make kind-phase3-deploy
        PHASE3_ENV=test make kind-phase3-gateway-deploy
        PHASE3_ENV=qa make kind-phase3-gateway-deploy
   Success: Each gateway is Programmed and its HTTPRoute is Accepted.
   Failure: The gateway needs the Phase 3 GatewayClass from step 3, and its
   namespace must be owned by the same environment.

5. Verify each environment through its gateway.
   Run: PHASE3_ENV=demo make kind-phase3-gateway-check
        PHASE3_ENV=test make kind-phase3-gateway-check
        PHASE3_ENV=qa make kind-phase3-gateway-check
   Success: The frontend page and the three proxied backend routes answer, and
   the backend pod belongs to the checked environment.
   Failure: A route that reaches another environment's pod means the manifests
   or the namespace wiring are wrong.

6. Optionally forward the gateway to the local browser.
   Run: PHASE3_ENV=test make kind-phase3-gateway-forward
   Success: The terminal reports forwarding on 127.0.0.1:8087.
   Failure: Another process holds the port; set PHASE3_GATEWAY_PORT.

7. Optionally share the demo gateway over private Tailscale HTTPS.
   Run: make kind-phase3-serve-https
        PHASE3_HOST=<host>.<tailnet>.ts.net make kind-phase3-check-https
   Success: The check reports the frontend and all three backend routes.
   Failure: Serve refuses to start when any route already exists, and the check
   needs a host name. Stop the existing Serve configuration first.

8. Remove what this workflow created.
   Run: PHASE3_ENV=<env> make kind-phase3-gateway-remove
        PHASE3_ENV=<env> make kind-phase3-teardown
   Success: The gateway goes first, then the application; the namespace stays
   labelled as owned.
   Failure: Teardown refuses while a gateway remains, and the demo gateway
   refuses to leave while the test or QA gateways still exist.
EOF
