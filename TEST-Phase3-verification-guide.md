# Phase 3 verification guide

Command-by-command verification for three isolated environments behind their own
gateways. The design and the ordering rules are in
[docs/phase-3-gateways.md](docs/phase-3-gateways.md).

Every command below exists. All of them accept `PHASE3_ENV=demo|test|qa` and
default to `demo`.

## Prerequisites

The lab profile `env.test-0.base-back-front` selects the kind cluster `test-0`
and the kubectl context `kind-test-0`. Check it before anything else:

```bash
kubectl --context kind-test-0 get nodes
```

`Expect: one Ready node.` If this fails, start the lab first; nothing below
works without a cluster.

## 1. Manifests and ports, offline

```bash
make kind-phase3-test
```

`Expect: five "passed" lines.` This renders all three overlays and the two
gateways, and asserts the six local ports are unique and in range. It needs
`kubectl` but no running cluster.

## 2. Deploy the environments

```bash
PHASE3_ENV=demo make kind-phase3-deploy
PHASE3_ENV=test make kind-phase3-deploy
PHASE3_ENV=qa   make kind-phase3-deploy
```

`Expect: the two rollouts complete for each environment.` Each deploy builds the
images, creates the namespace when missing, labels it as owned, applies the
overlay, and waits for the rollout.

If it stops with `not managed by Phase 3`, the namespace already exists without
the ownership label. Inspect it instead of forcing the label onto it.

Verify:

```bash
PHASE3_ENV=demo make kind-phase3-check
PHASE3_ENV=test make kind-phase3-check
PHASE3_ENV=qa   make kind-phase3-check
```

`Expect: 1/1, 3/3, 5/5 and an HTTP check per environment.` The check calls the
frontend and the three backend routes from inside the frontend pod, then proves
the answering backend pod is in the same namespace.

## 3. Install the gateway

```bash
make kind-phase3-gateway-install
```

`Expect: the GatewayClass is Programmed and the gateway reports one address.`
This step is demo-only. It refuses to run when the Helm release, the CRDs, or the
GatewayClass already exist.

```bash
PHASE3_ENV=demo make kind-phase3-gateway-check
```

`Expect: "Gateway check passed: frontend and all three backend routes."`

## 4. Add the test and QA gateways

```bash
PHASE3_ENV=test make kind-phase3-gateway-deploy
PHASE3_ENV=qa   make kind-phase3-gateway-deploy
PHASE3_ENV=test make kind-phase3-gateway-check
PHASE3_ENV=qa   make kind-phase3-gateway-check
```

`Expect: one "Gateway check passed" line per environment.` Both reuse the
`phase3-demo` GatewayClass, so step 3 must have succeeded.

## 5. Local browser verification

```bash
PHASE3_ENV=demo make kind-phase3-forward          # http://127.0.0.1:8096
PHASE3_ENV=test make kind-phase3-gateway-forward  # http://127.0.0.1:8087
```

`Expect:`
- `8096` reaches the application directly.
- `8087` reaches it through the test gateway.
- Every page shows the joke card, `Ok`, and `(Served by: joke-app-...)`.

The two forwards use different ports, so they can run together. Keep each
terminal open; Ctrl-C stops it.

## 6. Private HTTPS

Keep the demo gateway forward running, then publish it:

```bash
PHASE3_ENV=demo make kind-phase3-gateway-forward
make kind-phase3-serve-https
```

`Expect: Serve prints the tailnet URL and stays in the foreground.`

Serve refuses to start when any Serve route already exists, so stop the existing
configuration before retrying.

Then check it from an authorized device:

```bash
PHASE3_HOST=<host>.<tailnet>.ts.net make kind-phase3-check-https
```

`Expect: "Phase 2 check passed: https://<host>:8443/".` The published port is
`PHASE3_HTTPS_PORT`, default `8443`; override it when it differs.

## 7. Teardown

Removal runs from the outside in. Each step refuses while the next object still
exists.

```bash
PHASE3_ENV=qa   make kind-phase3-gateway-remove
PHASE3_ENV=test make kind-phase3-gateway-remove
PHASE3_ENV=demo make kind-phase3-gateway-remove
PHASE3_ENV=qa   make kind-phase3-teardown
PHASE3_ENV=test make kind-phase3-teardown
PHASE3_ENV=demo make kind-phase3-teardown
```

`Expect: the gateways leave first, then the Deployments, Services, and ConfigMap.` The three namespaces stay, still labelled.

## Failure signals

| Symptom | Cause |
| ------- | ----- |
| `not managed by Phase 3` | The namespace exists without the ownership label. |
| `already exists; refusing to replace it` | The Helm release, GatewayClass, or gateway is present. Inspect it, do not force. |
| `not accepted` or `no address` | The GatewayClass from step 3 is missing or not Programmed. |
| Check answers with another environment's pod | The overlay or the route points at the wrong namespace. |
| `Serve is already configured` | Clear the existing Tailscale Serve routes first. |
