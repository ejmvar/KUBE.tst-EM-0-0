# Phase 3: isolated environments behind a gateway

Phase 3 runs one application release in three namespaces and puts each one
behind its own Gateway API gateway. It proves namespace isolation with the same
workloads, the same images, and no shared backend.

Read the plan without running anything:

```bash
make kind-phase3-explanation
```

## What exists

| Environment | Namespace | Replicas | Application port | Gateway port |
| ----------- | --------- | -------- | ---------------- | ------------ |
| `demo`      | `em-demo` | 1        | 8096             | 8086         |
| `test`      | `em-tst`  | 3        | 8097             | 8087         |
| `qa`        | `em-qa`   | 5        | 8098             | 8088         |

The application port is used by `kind-phase3-forward`. The gateway port is used
by `kind-phase3-gateway-forward` and by the Tailscale proxy. Both are
overridable with `PHASE3_APP_PORT` and `PHASE3_GATEWAY_PORT`, and Tailscale
HTTPS uses `PHASE3_HTTPS_PORT` (default `8443`).

Manifests live in `phase3/`:

- `phase3/base` holds the Deployment, Service, and nginx ConfigMap shared by all
  environments.
- `phase3/overlays/<env>` sets the namespace and the replica count.
- `phase3/gateway` holds the `EnvoyProxy`, the `GatewayClass`, and the demo
  `Gateway` and `HTTPRoute`.
- `phase3/gateways/<env>` holds the test and QA `Gateway` and `HTTPRoute`, which
  reuse the demo `GatewayClass`.

## Ports and ownership

Each namespace carries the label `phase3.kubernetes-lab.io/managed=<env>`. Every
command that changes a namespace checks that label first and refuses to touch a
namespace another phase created. That check is what keeps this workflow from
deleting the Phase 1 or Phase 2 resources.

## Sequence

The gateway must be installed before any environment reaches it, and an
environment must be deployed before its own gateway.

1. Deploy the demo environment, then install Envoy Gateway and the demo gateway.
   `gateway-install` refuses to run when a `phase3-envoy` Helm release, the
   Envoy Gateway CRDs, or the `phase3-demo` GatewayClass already exist. That
   refusal is intentional: it keeps a partial install from being replaced under
   a running workload.
2. Deploy the test and QA environments, then their gateways. They reference the
   `phase3-demo` GatewayClass, so step 1 has to succeed first.
3. Verify each environment through its gateway with `kind-phase3-gateway-check`.
   The check reads the `Gateway` address, fetches the page through it, and then
   asserts that the backend pod answering belongs to the environment under test.

```bash
PHASE3_ENV=demo make kind-phase3-deploy
make kind-phase3-gateway-install
make kind-phase3-gateway-check

PHASE3_ENV=test make kind-phase3-deploy
PHASE3_ENV=qa make kind-phase3-deploy
PHASE3_ENV=test make kind-phase3-gateway-deploy
PHASE3_ENV=qa make kind-phase3-gateway-deploy
PHASE3_ENV=test make kind-phase3-gateway-check
PHASE3_ENV=qa make kind-phase3-gateway-check
```

## Local verification without Tailscale

```bash
PHASE3_ENV=demo make kind-phase3-forward          # http://127.0.0.1:8096
PHASE3_ENV=test make kind-phase3-forward          # http://127.0.0.1:8097
PHASE3_ENV=test make kind-phase3-gateway-forward  # http://127.0.0.1:8087
```

The application forward and the gateway forward use different ports, so both
can run at the same time and the difference between "the app answers" and "the
gateway routes to the app" stays visible.

## Private HTTPS with Tailscale

Serve refuses to start when the host already has any Serve route, because
replacing an existing route would break whatever owns it. Clear or stop the
existing configuration first, keep the demo gateway forward running, then:

```bash
PHASE3_ENV=demo make kind-phase3-gateway-forward
make kind-phase3-serve-https
PHASE3_HOST=<host>.<tailnet>.ts.net make kind-phase3-check-https
```

`PHASE3_HOST` is the Tailscale machine name that holds the gateway forward, and
`PHASE3_HTTPS_PORT` selects the published port. Only the demo environment is
published this way; test and QA are verified locally or through their own
gateway address.

## Teardown

Removal runs in the reverse order of creation, and each step refuses to proceed
while the next object still exists:

```bash
PHASE3_ENV=qa   make kind-phase3-gateway-remove
PHASE3_ENV=test make kind-phase3-gateway-remove
PHASE3_ENV=demo make kind-phase3-gateway-remove
PHASE3_ENV=qa   make kind-phase3-teardown
PHASE3_ENV=test make kind-phase3-teardown
PHASE3_ENV=demo make kind-phase3-teardown
```

`gateway-remove` keeps the Envoy controller, the CRDs, and the Helm release. It
only removes the gateway objects this workflow created. The demo removal also
refuses while the test or QA gateways still exist, because they depend on its
GatewayClass.

Teardown removes the Deployments, Services, and ConfigMap but keeps the
namespaces and their ownership labels.

## Verification

The full command-by-command checks are in
[the Phase 3 verification guide](../TEST-Phase3-verification-guide.md).
