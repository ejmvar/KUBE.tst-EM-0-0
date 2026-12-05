# Phase 3 Complete Verification Guide
# From beginning to working endpoints

## Prerequisites (verify these first)

### 1. Cluster is running
```bash
kubectl --context kind-test-0 get namespaces -L phase3.kubernetes-lab.io/managed
```
Should show three namespaces: em-demo, em-tst, em-qa with correct labels.

### 2. Tailscale is ready
```bash
tailscale status --json | python3 -c "import sys,json; d=json.load(sys.stdin); print('Host online:', d['Self']['Online']); print('Tag:', d['Self']['Tags']); print('Tailnet:', d['CurrentTailnet']['Name'])"
```
Should show: Host online=true, Tag=["tag:demo"], Tailnet name

### 3. Applications are deployed
```bash
PHASE3_ENV=demo  kubectl --context kind-test-0 get deployment -n em-demo
PHASE3_ENV=test   kubectl --context kind-test-0 get deployment -n em-tst
PHASE3_ENV=qa    kubectl --context kind-test-0 get deployment -n em-qa
```
Should show 1/1, 3/3, 5/5 replicas ready respectively.

---

## Step 1: Validate Manifests

```bash
make kind-phase3-test
# or: mise run kind:phase3:test
```
This validates all three environment overlays have correct namespace, replica counts, proxy config, and gateway definitions.

**Expected output**: Multiple "passed" lines confirming manifests are correct.

---

## Step 2: Deploy All Three Environments

```bash
# Demo
PHASE3_ENV=demo make kind-phase3-deploy

# Test
PHASE3_ENV=test make kind-phase3-deploy

# QA
PHASE3_ENV=qa make kind-phase3-deploy
```

Each deploy:
- Builds Docker images (joke-app and phase3-minihealth)
- Creates/owns the namespace
- Applies kustomize overlays
- Waits for rollout

**Verify each**:
```bash
PHASE3_ENV=demo make kind-phase3-check
PHASE3_ENV=test  make kind-phase3-check
PHASE3_ENV=qa   make kind-phase3-check
```
Should show replica counts (1/1, 3/3, 5/5) and frontend + /api/ routes working.

---

## Step 3: (Optional) Local Gateway Forward for HTTP Verification

If you want to verify frontends via localhost (not Tailscale HTTPS):

```bash
PHASE3_ENV=demo  make kind-phase3-forward    # forwards to 127.0.0.1:8086
PHASE3_ENV=test   make kind-phase3-forward    # forwards to 127.0.0.1:8087
PHASE3_ENV=qa    make kind-phase3-forward    # forwards to 127.0.0.1:8088
```

Open in browser:
- `http://127.0.0.1:8086` (demo)
- `http://127.0.0.1:8087` (test)
- `http://127.0.0.1:8088` (QA)

Each should show three HTTP 200 results.

*Note: These forwards must remain running while in use. Ctrl-C stops them.*

---

## Step 4: Tailscale Service Admin Approval

This is the critical step that was missing. The Tailscale Services need administrator approval in the tailnet console.

### 4.1 Open the Tailscale Admin Console
Go to: **https://console.tailscale.com/admin/services**

### 4.2 Check Current Status
You should see:
- **phase3-demo**: 1 online (already approved/active) ✅
- **phase3-test**: 0 hosts (needs approval) ❌
- **phase3-qa**: 0 hosts (needs approval) ❌

### 4.3 Approve the Pending Services

For each of `phase3-test` and `phase3-qa`:

1. Find the service in the list
2. Select **Approve** on the intended cluster host
3. Confirm it shows **Connected** 
4. Wait a moment for the configuration to propagate

After approval, `tailscale serve status` should show all three services, and `tailscale serve get-config --all` should include all three.

### 4.4 Verify Services Are Active
```bash
tailscale serve status --json
# Should now show svc:phase3-demo, svc:phase3-test, svc:phase3-qa
```

```bash
tailscale serve get-config --all
# Should show all three services in the config
```

---

## Step 5: Verify HTTPS from Authorized Tailnet Device

Now that all three services are approved, verify each environment from any authorized tailnet device:

### 5.1 Find the HTTPS URLs
From the Tailscale console or run:
```bash
tailscale ip --json | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['Self']['DNSName'])"
# Should be: qq-l230.tailf9cefb.ts.net
```

The three HTTPS URLs are:
- `https://phase3-demo.<tailnet>.ts.net/`  (e.g., `https://phase3-demo.tailf9cefb.ts.net/`)
- `https://phase3-test.<tailnet>.ts.net/`  (e.g., `https://phase3-test.tailf9cefb.ts.net/`)
- `https://phase3-qa.<tailnet>.ts.net/`    (e.g., `https://phase3-qa.tailf9cefb.ts.net/`)

### 5.2 Run the Verification Checks

Replace `<tailnet>` with your actual tailnet name (from `tailscale status` output: `tailf9cefb.ts.net`):

```bash
# Demo
PHASE3_ENV=demo  PHASE3_HOST=phase3-demo.tailf9cefb.ts.net make kind-phase3-service-check

# Test
PHASE3_ENV=test   PHASE3_HOST=phase3-test.tailf9cefb.ts.net make kind-phase3-service-check

# QA
PHASE3_ENV=qa    PHASE3_HOST=phase3-qa.tailf9cefb.ts.net make kind-phase3-service-check
```

**Each check should print four `PASS` lines**:

1. ✅ TLS certificate validation passed
2. ✅ Frontend HTML page loaded
3. ✅ `/api/health` returns HTTP 200
4. ✅ `/api/` returns HTTP 200 with correct backend identity

### 5.3 Alternative: Browser Verification

Open each URL in a browser on any authorized tailnet device:
- `https://phase3-demo.tailf9cefb.ts.net/`
- `https://phase3-test.tailf9cefb.ts.net/`
- `https://phase3-qa.tailf9cefb.ts.net/`

Each page should show three HTTP 200 results with:
- A joke in the first card
- `Ok` in the second card
- `(Served by: joke-app-...)` in the third card

---

## Step 6: Teardown (when finished)

### 6.1 Stop Tailscale Services (admin must approve)
```bash
PHASE3_ENV=demo  make kind-phase3-service-stop
PHASE3_ENV=test   make kind-phase3-service-stop
PHASE3_ENV=qa    make kind-phase3-service-stop
```
Each drains the Service and prints a scoped removal command. Run that command to fully remove the Service configuration.

### 6.2 Remove Environment Overlays
```bash
PHASE3_ENV=demo  make kind-phase3-teardown
PHASE3_ENV=test   make kind-phase3-teardown
PHASE3_ENV=qa    make kind-phase3-teardown
```
Each removes the Deployment, Service, ConfigMap from its namespace. The namespace itself is retained (with ownership label).

### 6.3 Verify Teardown
```bash
kubectl --context kind-test-0 get namespaces -L phase3.kubernetes-lab.io/managed
# Three namespaces should still exist, labelled, but with no owned resources
```

### 6.4 Optional: Delete Kind Cluster
```bash
kind delete cluster --name test-0
```

---

## Quick Executive Summary

```bash
# 1. Validate
make kind-phase3-test

# 2. Deploy
PHASE3_ENV=demo    make kind-phase3-deploy
PHASE3_ENV=test    make kind-phase3-deploy
PHASE3_ENV=qa      make kind-phase3-deploy

# 3. (Optional) Local forwards
PHASE3_ENV=demo    make kind-phase3-forward
PHASE3_ENV=test    make kind-phase3-forward
PHASE3_ENV=qa      make kind-phase3-forward

# 4. ADMIN: Approve Tailscale Services
#    Go to: https://console.tailscale.com/admin/services
#    Approve: phase3-test, phase3-qa (phase3-demo already done)
#    Confirm: all three show "Connected"

# 5. Verify HTTPS
PHASE3_ENV=demo  PHASE3_HOST=phase3-demo.tailf9cefb.ts.net  make kind-phase3-service-check
PHASE3_ENV=test   PHASE3_HOST=phase3-test.tailf9cefb.ts.net  make kind-phase3-service-check
PHASE3_ENV=qa    PHASE3_HOST=phase3-qa.tailf9cefb.ts.net   make kind-phase3-service-check
# Should print: PASS PASS PASS PASS (for each environment)

# 6. Teardown
PHASE3_ENV=demo  make kind-phase3-service-stop
PHASE3_ENV=test   make kind-phase3-service-stop
PHASE3_ENV=qa    make kind-phase3-service-stop
PHASE3_ENV=demo  make kind-phase3-teardown
PHASE3_ENV=test   make kind-phase3-teardown
PHASE3_ENV=qa   make kind-phase3-teardown
```

---

## Troubleshooting

### If HTTPS check returns 502 (like we saw earlier):
1. Ensure the Service is **Approved** and **Connected** in Tailscale console
2. Run `tailscale serve status --json` to confirm all three services are listed
3. Ensure Tailscale client version is v1.86.0+
4. Check DNS resolution: `nslookup phase3-demo.tailf9cefb.ts.net`
5. Verify the gateway forward is running if using local HTTP verification
6. Rerun the check - transient 502 after rollout sometimes passes on retry

### If browser shows certificate error:
- This is expected for self-signed Tailscale certificates
- The browser may warn - this is normal
- The `make kind-phase3-service-check` command handles certificate validation programmatically

### If checks fail intermittently:
- QA sometimes returns 502 immediately after rollout; rerun the check
- Cause unconfirmed, but retry typically passes

---

**End of guide.**
