#!/bin/bash

#      1. Install Gateway API definitions
# kubectl apply --server-side -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.7.0/standard-install.yaml

m=$(
  cat <<LLLL

     This installs cluster-wide CRDs: the definitions that let Kubernetes accept resources such as GatewayClass, Gateway, HTTPRoute, and GRPCRoute.

     It does not start a proxy or route traffic. Think of it as installing the vocabulary, not the machinery.

     The Standard channel is a sensible starting point. But don’t run this exact command together with the Helm command yet:

     - Envoy Gateway’s Helm chart installs Gateway API and Envoy-specific CRDs by default.
     - Its published compatibility matrix lists Gateway API v1.6.1 for Envoy Gateway v1.10, not v1.7.0. That does not prove v1.7 fails; it means we should not assume
       this pairing is supported or tested.                                                                                                                            ▄
     - CRDs are shared by the whole cluster, so installation and upgrades need one clear owner.                                                                        █
                                                                                                                                                                       █
     For a fresh lab, I’d start with the versions bundled by the selected Envoy Gateway chart. If we want independently managed Standard-channel CRDs, Envoy           █
     documents a separate CRD-chart installation followed by the controller chart with CRD installation disabled.                                                      █
                                                                                                                                                                       █
     2. Install Envoy Gateway                                                                                                                                          █
                                                                                                                                                                       █
     helm install eg oci://docker.io/envoyproxy/gateway-helm \                                                                                                         ▀
       --version v1.10.0 \
       -n envoy-gateway-system \
       --create-namespace

     This installs the Envoy Gateway controller, plus CRDs by default. Once we create a GatewayClass and Gateway, the controller manages an Envoy Proxy data plane
     that actually handles traffic.

     These commands still do not create the three application routes, provide Tailscale access, or automatically give Envoy certificates for three Tailscale names.


     How it could fit together

     The target routing model is:

     Authorized tailnet client
             │ HTTPS: environment-specific name
             ▼
     Tailscale private entry point
             ▼
     Envoy Gateway / Envoy Proxy
             ├── demo name → demo frontend → demo backend
             ├── test name → test frontend → test backend
             └── qa name   → qa frontend   → qa backend

     Each environment’s HTTPRoute can live alongside its application. A shared Gateway can permit routes only from the three selected namespaces. Later, we can add a  █
     GRPCRoute when a real gRPC service exists.                                                                                                                        █
                                                                                                                                                                       █
     TLS boundary matters: Tailscale’s documented Envoy integration exposes Envoy using a Tailscale LoadBalancer, while Envoy terminates TLS using certificates        █
     configured on the Gateway. That published example uses custom domains, internal DNS, and cert-manager—not automatically three *.ts.net names. We should not       █
     assume it supplies those certificates to Envoy.                                                                                                                   █
                                                                                                                                                                       █
     For the first stage, I’d test a single demo hostname end-to-end, including certificate validation and preservation of the hostname. Then choose between           █
     extending that approach to three names or accepting the extra DNS/certificate infrastructure of custom domains. We should also test HTTP/2 and gRPC across the
     entire Tailscale-to-gateway path before claiming gRPC works.

       Envoy Gateway vs Traefik

     ┌──────────────────────────┬─────────────────────────────────────────────────────────────────┬─────────────────────────────────────────────────────────────────┐
     │                          │ Envoy Gateway                                                   │ Traefik Proxy                                                   │
     ├──────────────────────────┼─────────────────────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────┤
     │ Gateway API              │ Purpose-built around Gateway API                                │ Supports Gateway API alongside its other configuration          │
     │                          │                                                                 │ providers                                                       │
     ├──────────────────────────┼─────────────────────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────┤
     │ gRPC                     │ Supports GRPCRoute; extensive Envoy traffic features            │ Supports GRPCRoute; also supports gRPC and gRPC-Web features    │
     ├──────────────────────────┼─────────────────────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────┤
     │ Operating model          │ Controller configures separate Envoy proxy data plane; more     │ Often simpler to start with as a general-purpose Kubernetes     │
     │                          │ concepts to learn                                               │ proxy                                                           │
     ├──────────────────────────┼─────────────────────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────┤
     │ Advanced traffic control │ Strong fit for detailed traffic policies, security, and         │ Capable routing and middleware; some advanced features use      │
     │                          │ observability; some use Envoy-specific extensions               │ Traefik-specific configuration                                  │
     ├──────────────────────────┼─────────────────────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────┤
     │ Portability              │ Standard Gateway API routes are portable in principle;          │ Same caveat: verify the specific features and versions before   │
     │                          │ extensions are not                                              │ switching                                                       │
     ├──────────────────────────┼─────────────────────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────┤
     │ Tailscale integration    │ Tailscale publishes an Envoy Gateway integration guide          │ Possible architecture to investigate, but I have not verified   │
     │                          │                                                                 │ an equivalent end-to-end recipe for this setup                  │
     └──────────────────────────┴─────────────────────────────────────────────────────────────────┴─────────────────────────────────────────────────────────────────┘

     My choice: Envoy Gateway. It matches your Gateway API learning goal, has a documented Tailscale integration, and gives us a strong foundation for future gRPC.
     Traefik is a valid alternative, especially if simpler general-purpose proxy operations become more important than Envoy-specific capabilities; gRPC alone does
     not rule it out.


  ┃  ok, remember to document this "Phase3_3-namespaces_gateway-api" and its make/mise/just/scripts for setup, teardown, test and whatever task involved
  ┃  ok, remember to document this phase and add its make/mise/just/scripts for setup, teardown, test and whatever task involved

     I’ll include those as requirements for this phase:

     - A runbook covering architecture, prerequisites, deployment, verification, troubleshooting, and teardown.
     - Repeatable implementations in scripts/, exposed through Make, Just, and mise.
     - A read-only explanation task with ordered steps and success/failure signals.
     - Scoped teardown that preserves existing clusters, namespaces, Tailscale routes, and shared CRDs unless explicitly selected.                                     ▄
     - Tests at each stage, including a live authorized-tailnet HTTPS check and a denied-client check where feasible.                                                  █
                                                                                                                                                                       █
     The first implementation slice will prove demo end-to-end before adding test and QA.                                                                              █
                                                                                                                                                                       █
     We’re still in Plan mode. Switch agents when you’re ready for implementation.                                                                                     █



LLLL
)

# ==============================
# --- ENVOY
# To test Envoy Gateway locally right now, you can install the Gateway API CRDs and the controller in a single command using Helm:
# bash
helm install eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 -n envoy-gateway-system --create-namespace

# ---
