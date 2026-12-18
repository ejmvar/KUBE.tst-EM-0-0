default:
    @just --list

# Run the backend app and curl to test
backend-run-local:
  timeout 30 uv run backend/src/backend/app.py &
  curl localhost:8080
  tmux new -s kube-back-run

# Run the backend local-mode test three times.
backend-test-local:
    cd backend && uv run --group dev pytest tests/test_app_local.py -q --count=3

# Build the backend Docker image for local development.
backend-image-build-local:
    docker build -t joke-app:1.0 -f backend/src/backend/Dockerfile backend

# 00-00-guides:
k00-00-guides:
  echo "# https://kubezilla.io/kubernetes-learning-path-2026-first-cluster-to-production/"

# 00-00 initial cluster deletion: kind
k00-00-cluster-delete:
    echo "# Initial state: these may exist"
    kind get clusters
    kubectl cluster-info --context kind-kind

    kind delete cluster -n kind
    echo "# Final state: all must fail"
    kind get clusters
    kubectl cluster-info --context kind-kind

# 00-00 initial cluster creation: kind
k00-00-cluster-create:
    kind create cluster
    kubectl cluster-info --context kind-kind

# 01-00 deploy "Google Sample Bootcamp": Deploy the sample app and check the Deployment:
k01-00-deploy-gsb:
  kubectl create deployment kubernetes-bootcamp --image=gcr.io/google-samples/kubernetes-bootcamp:v1
  kubectl get deployments

# 01-01: Expose it with a Service, then inspect the Service:
k01-01-service:
  kubectl expose deployment/kubernetes-bootcamp --type="NodePort" --port 8080
  kubectl describe services/kubernetes-bootcamp

# Scale it out, then do a rolling update and roll it back:
k02-01-scale-out:
  kubectl scale deployments/kubernetes-bootcamp --replicas=4
# Rollout new version
k02-02-rollout-new-version:
  kubectl set image deployments/kubernetes-bootcamp kubernetes-bootcamp=docker.io/jocatalin/kubernetes-bootcamp:v2
  kubectl rollout status deployments/kubernetes-bootcamp
# Rollback: UNDO Rollout new version
k02-03-rollback-new-version:
  kubectl rollout undo deployments/kubernetes-bootcamp


# kubectl get pods
w-pods:
  watch -d kubectl get pods
# kubectl describe
w-describe:
  watch -d kubectl describe

# Create the em-tst-00 lab with mise.
kind-up:
    mise run kind:up

# Check the em-tst-00 lab with mise.
kind-check:
    mise run kind:check

# Delete only the em-tst-00 lab with mise.
kind-down:
    mise run kind:down

# Explain the Phase 0 workflow.
kind-phase0-explanation:
    @bash scripts/kind-phase0-explanation.sh

# Copy lab files to Acer over SSH.
kind-phase0-stage-acer:
    bash scripts/kind-phase0.sh stage-acer

# Check the target host and container runtime.
kind-phase0-preflight:
    mise run kind:phase0:preflight

# Install the pinned kind and kubectl versions.
kind-phase0-install-tools:
    bash scripts/kind-phase0.sh install-tools

# Check the existing lab without changing it.
kind-phase0-check:
    mise run kind:phase0:check

# Create, check, and delete a disposable lab.
kind-phase0-smoke:
    mise run kind:phase0:smoke

# On Acer, verify backend HTTP and rollback.
backend-smoke-acer:
    mise run backend:smoke-acer

# Explain the backend smoke workflow.
backend-smoke-acer-explanation:
    @bash scripts/backend-smoke-acer-explanation.sh

# Start the local Flask development server.
backend-local-serve:
    bash scripts/backend-local-serve.sh

# Verify the three Flask endpoints over HTTP.
backend-local-check:
    bash scripts/test-curl--local-backend.sh

# Explain local Flask verification.
backend-local-explanation:
    @bash scripts/backend-local-explanation.sh

# Build a versioned backend image.
backend-kind-build:
    bash scripts/backend-kind.sh build

# Load the image into the kind nodes.
backend-kind-load:
    mise run backend:kind:load

# Deploy the first backend version in kind.
backend-kind-deploy:
    mise run backend:kind:deploy

# Replace the running backend image in kind.
backend-kind-rollout:
    mise run backend:kind:rollout

# Forward the backend Service to port 8082.
backend-kind-forward:
    mise run backend:kind:forward

# Explain the versioned backend workflow.
backend-kind-explanation:
    @bash scripts/backend-kind-explanation.sh

# Create or check the selected lab namespace.
kind-namespace:
    mise run kind:namespace

# Explain old-cluster removal and new-profile creation.
kind-profile-rebuild-explanation:
    @bash scripts/kind-profile-rebuild-explanation.sh

# Build, load, and deploy Minihealth to kind.
minihealth-kind-deploy:
    bash scripts/minihealth-kind.sh deploy

# Forward Minihealth to localhost:8083.
minihealth-kind-forward:
    bash scripts/minihealth-kind.sh forward

# Verify the frontend and its three API routes.
minihealth-kind-check:
    bash scripts/test-minihealth-kind.sh

# Explain the Minihealth kind workflow.
minihealth-kind-explanation:
    @bash scripts/minihealth-kind-explanation.sh

# Deploy Flask and Minihealth in separate kind namespaces.
kind-phase1-deploy:
    mise run kind:phase1:deploy

# Verify Minihealth and its proxied Flask routes.
kind-phase1-check:
    mise run kind:phase1:check

# Forward Minihealth to the local browser.
kind-phase1-forward:
    mise run kind:phase1:forward

# Explain Phase 1 without running it.
kind-phase1-explanation:
    @bash scripts/kind-phase1-explanation.sh

# Share the local frontend privately with Tailscale.
kind-phase2-serve:
    mise run kind:phase2:serve

# Check the frontend through its Tailscale name.
kind-phase2-check:
    mise run kind:phase2:check

# Share the local frontend over private Tailscale HTTPS.
kind-phase2-serve-https:
    mise run kind:phase2:serve-https

# Check the frontend over Tailscale HTTPS.
kind-phase2-check-https:
    mise run kind:phase2:check-https

# Explain Phase 2 without running it.
kind-phase2-explanation:
    @bash scripts/kind-phase2-explanation.sh

# Test Phase 2 routing without a cluster or Tailscale.
kind-phase2-test:
    bash scripts/test-kind-phase2.sh

# Explain the Phase 3 gateway workflow.
kind-phase3-explanation:
    @bash scripts/kind-phase3-explanation.sh

# Test the Phase 3 demo manifests.
kind-phase3-test:
    bash scripts/test-kind-phase3.sh

# Deploy the Phase 3 demo.
kind-phase3-deploy:
    bash scripts/kind-phase3.sh deploy

# Verify the Phase 3 demo.
kind-phase3-check:
    bash scripts/kind-phase3.sh check

# Forward the Phase 3 demo to localhost.
kind-phase3-forward:
    bash scripts/kind-phase3.sh forward

# Remove only the Phase 3 demo resources.
kind-phase3-teardown:
    bash scripts/kind-phase3.sh teardown

# Install Envoy and the Phase 3 gateway.
kind-phase3-gateway-install:
    bash scripts/kind-phase3.sh gateway-install

# Deploy the selected test or QA gateway.
kind-phase3-gateway-deploy:
    bash scripts/kind-phase3.sh gateway-deploy

# Inspect the Phase 3 gateway.
kind-phase3-gateway-check:
    bash scripts/kind-phase3.sh gateway-check

# Forward the Phase 3 gateway locally.
kind-phase3-gateway-forward:
    bash scripts/kind-phase3.sh gateway-forward

# Remove only the Phase 3 gateway.
kind-phase3-gateway-remove:
    bash scripts/kind-phase3.sh gateway-remove

# Serve the demo gateway privately over Tailscale HTTPS.
kind-phase3-serve-https:
    bash scripts/kind-phase3.sh serve-https

# Check the demo through Tailscale HTTPS.
kind-phase3-check-https:
    bash scripts/kind-phase3.sh check-https

# Explain the k0s cluster workflow.
k0s-cluster-explanation:
    @bash scripts/k0s-cluster-explanation.sh

# Report the k0s host, binary, service, and cluster read-only.
k0s-cluster-state:
    mise run k0s:cluster:state

# Check host, tools, sudo, cgroup, memory, disk, and ports.
k0s-cluster-preflight:
    mise run k0s:cluster:preflight

# Download and verify the pinned k0s binary.
k0s-cluster-install-tools:
    mise run k0s:cluster:install-tools

# Install and start the single-node k0s cluster.
k0s-cluster-up:
    mise run k0s:cluster:up

# Verify the k0s cluster without changing it.
k0s-cluster-check:
    mise run k0s:cluster:check

# Stop, reset, and remove the local k0s kubeconfig.
k0s-cluster-down:
    mise run k0s:cluster:down

# Create, check, and delete a disposable k0s cluster.
k0s-cluster-smoke:
    mise run k0s:cluster:smoke

# Prove the whole path from zero clusters and back.
k0s-verify:
    mise run k0s:verify

# Explain the k0s environment workflow.
k0s-envs-explanation:
    @bash scripts/k0s-envs-explanation.sh

# Build the app image and import it into k0s.
k0s-envs-build:
    mise run k0s:envs:build

# Deploy dev, test, qa, and prod with two pods each.
k0s-envs-deploy:
    mise run k0s:envs:deploy

# Verify two Ready pods and Service DNS per environment.
k0s-envs-check:
    mise run k0s:envs:check

# Delete only the managed environment namespaces.
k0s-envs-teardown:
    mise run k0s:envs:teardown

# Test the k0s scripts and manifests without a cluster.
k0s-test:
    mise run k0s:test

# Explain Phase 2 without running it.
# Explain the post-reboot review and autostart steps.
boot-autostart-explanation:
    @bash scripts/boot-recovery-explanation.sh

# Report the runtime, linger, the unit, and both clusters.
boot-state:
    mise run boot:state

# Print the post-reboot verdict for both clusters.
boot-check:
    mise run boot:check

# Enable the user unit that restores clusters at boot.
boot-autostart-enable:
    mise run boot:autostart:enable

# Disable the autostart unit only.
boot-autostart-disable:
    mise run boot:autostart:disable

# Run the unit body now instead of rebooting.
boot-autostart-run:
    mise run boot:autostart:run

# Test the boot-recovery scripts without a cluster.
boot-test:
    mise run boot:test

# Explain the lab VM workflow.
vm-explanation:
    @bash scripts/vm-provision-explanation.sh

# Report libvirt, the network, the disk, the VM, and its address.
vm-state:
    mise run vm:state

# Check every prerequisite for the lab VM.
vm-preflight:
    mise run vm:preflight

# Write the cloud-init file from an SSH public key.
vm-user-data:
    mise run vm:user-data

# Copy the cloud image into the libvirt pool and resize it.
vm-stage:
    mise run vm:stage

# Create the lab VM with virt-install --import.
vm-create:
    mise run vm:create

# Start an existing VM that is shut off.
vm-start:
    mise run vm:start

# Mark the VM to start when the host boots.
vm-autostart:
    mise run vm:autostart

# Print the guest IPv4 address.
vm-ip:
    mise run vm:ip

# Destroy the lab VM and remove its storage.
vm-destroy:
    mise run vm:destroy

# Test the VM scripts without libvirt or a VM.
vm-test:
    mise run vm:test

# Read the cluster state over ssh, read-only.
k0s-status-remote:
    VM_HOST=${VM_HOST:?set VM_HOST, see make vm-ip} mise run k0s:status:remote

# Explain the remote status workflow.
k0s-status-remote-explanation:
    @bash scripts/k0s-status-remote-explanation.sh

# Test the remote status script with a stubbed ssh.
k0s-status-remote-test:
    mise run k0s:status:remote:test

k0s-storage-state:
    mise run k0s:storage:state

# Install the pinned provisioner and default class.
k0s-storage-install:
    mise run k0s:storage:install

# Verify claims are Bound and /global-data is writable.
k0s-storage-check:
    mise run k0s:storage:check

# Remove the provisioner and the class only.
k0s-storage-teardown:
    mise run k0s:storage:teardown

# Test the storage workflow without a cluster.
k0s-storage-test:
    mise run k0s:storage:test

# Write a workstation kubeconfig pointing at the guest.
k0s-kubeconfig:
    VM_HOST=${VM_HOST:?set VM_HOST, see make vm-ip} mise run k0s:kubeconfig

# Test the kubeconfig helper with a stubbed ssh.
k0s-kubeconfig-test:
    mise run k0s:kubeconfig:test

# Start the NFS stack for ReadWriteMany.
k0s-storage-install-nfs:
    mise run k0s:storage:install-nfs

# Verify the NFS stack read-only.
k0s-storage-check-nfs:
    mise run k0s:storage:check-nfs
# Prove two replicas of an environment share env-data.
k0s-rwx-proof:
    mise run k0s:rwx-proof

# Explain the RWX proof, read-only.
k0s-rwx-proof-explanation:
    mise run k0s:rwx-proof:explanation

# Test the RWX proof with a stubbed kubectl.
k0s-rwx-proof-test:
    mise run k0s:rwx-proof:test
# Report the world-data volumes and claims.
k0s-world-data-state:
    mise run k0s:world-data:state

# Create the per-environment world-data volumes.
k0s-world-data-install:
    mise run k0s:world-data:install

# Verify world-data is bound and isolated.
k0s-world-data-check:
    mise run k0s:world-data:check

# Explain the world-data workflow, read-only.
k0s-world-data-explanation:
    mise run k0s:world-data:explanation

# Test the world-data workflow with a stubbed kubectl.
k0s-world-data-test:
    mise run k0s:world-data:test
# Report the RustFS pod and services.
k0s-rustfs-state:
    mise run k0s:rustfs:state

# Install RustFS and generate its root credentials.
k0s-rustfs-install:
    mise run k0s:rustfs:install

# Verify RustFS is up and refusing anonymous access.
k0s-rustfs-check:
    mise run k0s:rustfs:check

# Explain the RustFS workflow, read-only.
k0s-rustfs-explanation:
    mise run k0s:rustfs:explanation
# Create the buckets and write-only keys per environment.
k0s-rustfs-keys:
    mise run k0s:rustfs:keys

# Prove each environment key is write-only and scoped.
k0s-rustfs-verify:
    mise run k0s:rustfs:verify
# Test the RustFS workflow with a stubbed kubectl.
k0s-rustfs-test:
    mise run k0s:rustfs:test
# Report bytes stored and fill rate per environment.
k0s-rustfs-report:
    mise run k0s:rustfs:report

# Explain the storage report, read-only.
k0s-rustfs-report-explanation:
    mise run k0s:rustfs:report:explanation

# Test the storage report with a stubbed kubectl.
k0s-rustfs-report-test:
    mise run k0s:rustfs:report:test
# Apply the per-environment object expiry.
k0s-rustfs-retention:
    mise run k0s:rustfs:retention
# Expose the object store over Tailscale TLS.
k0s-rustfs-serve:
    mise run k0s:rustfs:serve
# Open the RustFS console through a local port-forward.
k0s-rustfs-console:
    mise run k0s:rustfs:console

# Verify every environment's permission model in one run.
k0s-rustfs-verify-all:
    mise run k0s:rustfs:verify-all
