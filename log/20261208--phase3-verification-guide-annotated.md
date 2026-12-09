> Archived session transcript, kept for reference only.
> It is not runnable: the `kind-phase3-service-*` commands and
> `scripts/kind-phase3-services.sh` mentioned below were never committed.
> The maintained runbook is `../docs/phase-3-gateways.md`.

#!/bin/bash
#
#
#
#
KUBE_CONTEXT=kind-test-0
KUBE_NAMESPACES="demo|qa|test"

echo "### 1. Cluster is running"
# kubectl --context kind-test-0 get namespaces -L phase3.kubernetes-lab.io/managed
# kubectl --context kind-test-0 get namespaces -L phase3.kubernetes-lab.io/managed | grep -iE "demo|qa|test"
kubectl --context ${KUBE_CONTEXT} get namespaces -L phase3.kubernetes-lab.io/managed | grep -iE ${KUBE_NAMESPACES}

echo "#   Should show three namespaces: em-demo, em-tst, em-qa with correct labels.   "
echo "# ---"
echo "### 2. Tailscale is ready"
tailscale status --json | python3 -c "import sys,json; d=json.load(sys.   
  stdin); print('Host online:', d['Self']['Online']); print('Tag:',           
  d['Self']['Tags']); print('Tailnet:', d['CurrentTailnet']['Name'])"

echo
echo ""
echo "# ---"
echo ""### 3. Applications are deployed
PHASE3_ENV=demo kubectl --context kind-test-0 get deployment -n em-demo
PHASE3_ENV=test kubectl --context kind-test-0 get deployment -n em-tst
PHASE3_ENV=qa kubectl --context kind-test-0 get deployment -n em-qa

echo
echo ""
echo "# ---"
echo ""## Step 1: Validate Manifests
make kind-phase3-test #  # or: mise run kind:phase3:test
m=$(
  cat <<LLLL
  This validates all three environment overlays have correct namespace,
  replica counts, proxy config, and gateway definitions.
                                                                              
  Expected output: Multiple "passed" lines confirming manifests are correct.
LLLL
)
echo
echo ""
echo "# ---"
echo ""## Step 2: Deploy All Three Environments
m=$(
  cat <<LLLL
                                                                              
    # Demo
    PHASE3_ENV=demo make kind-phase3-deploy
  
    # Test
    PHASE3_ENV=test make kind-phase3-deploy
    
    # QA                                                                      
    PHASE3_ENV=qa make kind-phase3-deploy                                     
  
  Each deploy:
  
  • Builds Docker images (joke-app and phase3-minihealth)
  • Creates/owns the namespace
  • Applies kustomize overlays
  • Waits for rollout


  Verify each:

    PHASE3_ENV=demo make kind-phase3-check
    PHASE3_ENV=test  make kind-phase3-check
    PHASE3_ENV=qa   make kind-phase3-check

  Should show replica counts (1/1, 3/3, 5/5) and frontend + /api/ routes      
  working.


LLLL
)
echo
echo ""
echo "# ---"
echo "## Step 3: (Optional) Local Gateway Forward for HTTP Verification"
m=$(
  cat <<LLLL


  If you want to verify frontends via localhost (not Tailscale HTTPS):        
  Open in browser:

    PHASE3_ENV=demo PHASE3_PORT=8086  make kind-phase3-forward    # forwards to 127.0.0.1:8086 
    •  http://127.0.0.1:8086  (demo)

    PHASE3_ENV=test PHASE3_PORT=8087  make kind-phase3-forward    # forwards to 127.0.0.1:8087
    •  http://127.0.0.1:8087  (test)

    PHASE3_ENV=qa   PHASE3_PORT=8088  make kind-phase3-forward    # forwards to 127.0.0.1:8088 
    •  http://127.0.0.1:8088  (QA)

  Each should show three HTTP 200 results.

  Note: These forwards must remain running while in use. Ctrl-C stops them.   




LLLL
)
echo
echo ""
echo "# ---"
echo "Same FORWARD as prev task"

PHASE3_ENV=demo PHASE3_PORT=8086 make kind-phase3-forward # forwards to 127.0.0.1:8086
PHASE3_ENV=test PHASE3_PORT=8087 make kind-phase3-forward # forwards to 127.0.0.1:8087
PHASE3_ENV=qa PHASE3_PORT=8088 make kind-phase3-forward   # forwards to 127.0.0.1:8088

curl http://localhost:8086
curl http://localhost:8087
curl http://localhost:8088

# tailscale serve --service=svc:phase3-demo
# tailscale serve --service=svc:phase3-test
# tailscale serve --service=svc:phase3-qa

PHASE3_ENV=qa   make kind-phase3-service-start
# ❯ PHASE3_ENV=qa   make kind-phase3-service-start 
# bash scripts/kind-phase3-services.sh start
# This machine is configured as a service proxy for svc:phase3-qa, but approval from an admin is required. Once approved, it will be available in your Tailnet as:
#
# https://phase3-qa.tailf9cefb.ts.net/
# |-- proxy http://127.0.0.1:8088
#
# Serve started and running in the background.
# To disable the proxy, run: tailscale serve --service=svc:phase3-qa --https=443 off
# To remove config for the service, run: tailscale serve clear svc:phase3-qa


These ports are also the defaults used by `kind-phase3-gateway-forward` and
the Tailscale Service proxies. Stop the direct forwards before starting the
corresponding Gateway forwards on the same ports. Direct application forwards
do not verify Gateway routing.

So: kill the terminal having:
❯ PHASE3_ENV=qa   PHASE3_PORT=8088  make kind-phase3-forward    # forwards to 127.0.0.1:8088 




# Now add GATEWAY FORWARD for HTTPS:
PHASE3_ENV=demo PHASE3_PORT=8086 make kind-phase3-gateway-forward

PHASE3_ENV=test PHASE3_PORT=8087 make kind-phase3-gateway-forward
curl https://phase3-test.tailf9cefb.ts.net:443/
curl https://phase3-test.tailf9cefb.ts.net/


PHASE3_ENV=qa PHASE3_PORT=8087 make kind-phase3-gateway-forward
curl https://phase3-qa.tailf9cefb.ts.net:443/
curl https://phase3-qa.tailf9cefb.ts.net/


PHASE3_ENV=test make kind-phase3-service-start   !!!!!!!!!
# bash scripts/kind-phase3-services.sh start
# This machine is configured as a service proxy for svc:phase3-test, but approval from an admin is required. Once approved, it will be available in your Tailnet as:
# 
# https://phase3-test.tailf9cefb.ts.net/
# |-- proxy http://127.0.0.1:8087
# 
# Serve started and running in the background.
# To disable the proxy, run: tailscale serve --service=svc:phase3-test --https=443 off
# To remove config for the service, run: tailscale serve clear svc:phase3-test


PHASE3_ENV=test PHASE3_HOST=phase3-test.tailf9cefb.ts.net make kind-phase3-service-check



PHASE3_ENV=qa PHASE3_PORT=8088 make kind-phase3-gateway-forward

PHASE3_ENV=demo PHASE3_HOST=phase3-demo.tailf9cefb.ts.net make kind-phase3-service-check
curl https://phase3-demo.tailf9cefb.ts.net:443/

PHASE3_ENV=test PHASE3_HOST=phase3-test.tailf9cefb.ts.net make kind-phase3-service-check
curl https://phase3-test.tailf9cefb.ts.net:443/

PHASE3_ENV=qa PHASE3_HOST=phase3-demo.tailf9cefb.ts.net make kind-phase3-service-check
curl https://phase3-qa.tailf9cefb.ts.net:443/



curl https://localhost:8086
curl https://localhost:8087
curl https://localhost:8088

curl https://phase3-demo.tailf9cefb.ts.net
curl https://phase3-test.tailf9cefb.ts.net
curl https://phase3-qa.tailf9cefb.ts.net

echo
echo ""### 4. Direct application forward for local HTTP verification
echo "# ---"
m=$(cat<<LLLL

These ports are also the defaults used by `kind-phase3-gateway-forward` and
the Tailscale Service proxies. Stop the direct forwards before starting the
corresponding Gateway forwards on the same ports. Direct application forwards
do not verify Gateway routing.

kill or break every:
  make kind-phase3-gateway-forward
before running its:
  make kind-phase3-gateway-forward



LLLL
)
echo ""
echo
echo ""
echo "# ---"
echo ""# 5. Admin: approve 3 Tailscale Services in console
m=$(cat<<LLLL

kubectl --context kind-test-0 get pods -A -l app=joke-app -o custom-columns='NAMESPACE:.metadata.namespace,NAME:.metadata.name,READY:.status.phase' --no-headers; ss -ltnp | grep -E ':808[4678] ' || true; make -n kind-phase3-forward; just --dry-run kind-phase3-forward; git diff --check


LLLL
)
echo
echo ""
echo "# ---"

m=$(cat<<LLLL


     make kind-phase3-service-start connects the Tailscale Service to your local Gateway forward.

     For PHASE3_ENV=test, it:

     1. Checks that localhost:8087 reaches a backend pod in em-tst.
     2. Configures phase3-test.tailf9cefb.ts.net to serve HTTPS on port 443.
     3. Proxies requests to http://127.0.0.1:8087, which forwards them through the test Gateway.

     So the request path is:

     Browser → Tailscale HTTPS → localhost:8087 → test Gateway → application
                                                                                                       ▄
     It does not deploy the application or start the Gateway forward. Keep that forward running;       █
     otherwise HTTPS will lose its upstream. The Service configuration remains after the start         █
     command exits, so you don’t need to run it again while it’s configured.                           █
                                                                                                       █

LLLL
)

echo ""
echo
echo ""
echo "# ---"

m=$(cat<<LLLL


     1. Keep the QA Gateway forward running

     You already started it. If you need to restart it later, use a dedicated terminal:

     PHASE3_ENV=qa make kind-phase3-gateway-forward

     2. Start the QA Tailscale Service

     In another terminal, from the project root:

     PHASE3_ENV=qa make kind-phase3-service-start

     This validates the QA Gateway and connects phase3-qa HTTPS to port 8088.

     3. Verify HTTPS

     PHASE3_ENV=qa PHASE3_HOST=phase3-qa.tailf9cefb.ts.net make kind-phase3-service-check

     Success looks like:

     Phase 2 check passed: https://phase3-qa.tailf9cefb.ts.net:443/

     4. Open it in a browser

     On an authorized Tailscale device, visit:

     https://phase3-qa.tailf9cefb.ts.net/                                                              █
                                                                                                       █
     Keep the Gateway-forward terminal running while using the endpoint.                               █


LLLL
)

echo ""
echo
echo ""
echo "# ---"
echo ""
echo
echo ""
echo "# ---"
echo ""
echo
echo ""
echo "# ---"
echo ""
echo
echo ""
echo "# ---"
echo ""
echo
echo ""
echo "# ---"
echo ""
echo
echo ""
echo "# ---"
