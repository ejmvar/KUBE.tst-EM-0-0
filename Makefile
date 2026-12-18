.DEFAULT_GOAL := help

.PHONY: backend-test-local backend-image-build-local kind-create-cluster kind-delete-cluster kind-get-clusters help
.PHONY: kind-up kind-check kind-down
.PHONY: kind-phase0-explanation kind-phase0-stage-acer kind-phase0-preflight kind-phase0-install-tools kind-phase0-check kind-phase0-smoke
.PHONY: backend-smoke-acer backend-smoke-acer-explanation

backend-test-local: # run backend local-mode tests once
	cd backend && uv run --group dev pytest tests/test_app_local.py -q

backend-image-build-local: # build the backend Docker image for local development
	docker build -t joke-app:1.0 -f backend/src/backend/Dockerfile backend

kind-create-cluster: # create a kind cluster using the config file
	kind create cluster --config kind_cluster_em-demo-0-0-0_30080.yml
kind-delete-cluster: # delete the kind cluster
	kind delete cluster --name em-demo-0-0-0
kind-get-clusters: # verify which clusters are available
	kind get clusters

kind-up: # create the em-tst-00 lab with mise
	mise run kind:up
kind-check: # check the em-tst-00 lab with mise
	mise run kind:check
kind-down: # delete only the em-tst-00 lab with mise
	mise run kind:down

kind-phase0-explanation: # explain the Phase 0 workflow
	bash scripts/kind-phase0-explanation.sh
kind-phase0-stage-acer: # copy lab files to Acer over SSH
	bash scripts/kind-phase0.sh stage-acer
kind-phase0-preflight: # check the target host and container runtime
	mise run kind:phase0:preflight
kind-phase0-install-tools: # install the pinned kind and kubectl versions
	bash scripts/kind-phase0.sh install-tools
kind-phase0-check: # check the existing lab without changing it
	mise run kind:phase0:check
kind-phase0-smoke: # create, check, and delete a disposable lab
	mise run kind:phase0:smoke
backend-smoke-acer: # on Acer, verify backend HTTP and rollback
	mise run backend:smoke-acer
backend-smoke-acer-explanation: # explain the backend smoke workflow
	bash scripts/backend-smoke-acer-explanation.sh


.PHONY: backend-local-serve backend-local-check backend-local-explanation
backend-local-serve: # start the local Flask development server
	bash scripts/backend-local-serve.sh
backend-local-check: # verify the three Flask endpoints over HTTP
	bash scripts/test-curl--local-backend.sh
backend-local-explanation: # explain local Flask verification
	bash scripts/backend-local-explanation.sh

.PHONY: backend-kind-build backend-kind-load backend-kind-deploy backend-kind-rollout backend-kind-forward backend-kind-explanation
backend-kind-build: # build a versioned backend image
	bash scripts/backend-kind.sh build
backend-kind-load: # load the image into the kind nodes
	mise run backend:kind:load
backend-kind-deploy: # deploy the first backend version in kind
	mise run backend:kind:deploy
backend-kind-rollout: # replace the running backend image in kind
	mise run backend:kind:rollout
backend-kind-forward: # forward the backend Service to port 8082
	mise run backend:kind:forward
backend-kind-explanation: # explain the versioned backend workflow
	bash scripts/backend-kind-explanation.sh

.PHONY: kind-namespace kind-profile-rebuild-explanation
kind-namespace: # create or check the selected lab namespace
	mise run kind:namespace
kind-profile-rebuild-explanation: # explain old-cluster removal and new-profile creation
	@bash scripts/kind-profile-rebuild-explanation.sh

.PHONY: minihealth-kind-deploy minihealth-kind-forward minihealth-kind-check minihealth-kind-explanation
minihealth-kind-deploy: # build, load, and deploy Minihealth to kind
	bash scripts/minihealth-kind.sh deploy
minihealth-kind-forward: # forward Minihealth to localhost:8083
	bash scripts/minihealth-kind.sh forward
minihealth-kind-check: # verify the frontend and its three API routes
	bash scripts/test-minihealth-kind.sh
minihealth-kind-explanation: # explain the Minihealth kind workflow
	bash scripts/minihealth-kind-explanation.sh


# ==============================
# kind-phase1
# ------------------------------
.PHONY: kind-phase1-deploy kind-phase1-check kind-phase1-forward kind-phase1-explanation
kind-phase1-deploy: # deploy Flask and Minihealth in separate kind namespaces
	mise run kind:phase1:deploy
kind-phase1-check: # verify Minihealth and its proxied Flask routes
	mise run kind:phase1:check
kind-phase1-forward: # forward Minihealth to the local browser
	mise run kind:phase1:forward
kind-phase1-explanation: # explain Phase 1 without running it
	bash scripts/kind-phase1-explanation.sh

.PHONY: kind-phase2-serve kind-phase2-check kind-phase2-test kind-phase2-explanation
kind-phase2-serve: # share the local frontend privately with Tailscale
	mise run kind:phase2:serve
kind-phase2-check: # check the frontend through its Tailscale name
	mise run kind:phase2:check
kind-phase2-serve-https: # share the local frontend over private Tailscale HTTPS
	mise run kind:phase2:serve-https
kind-phase2-check-https: # check the frontend over Tailscale HTTPS
	mise run kind:phase2:check-https
kind-phase2-test: # test Phase 2 routing without a cluster or Tailscale
	bash scripts/test-kind-phase2.sh
kind-phase2-explanation: # explain Phase 2 without running it
	bash scripts/kind-phase2-explanation.sh

.PHONY: kind-phase3-test kind-phase3-deploy kind-phase3-check kind-phase3-forward kind-phase3-teardown kind-phase3-gateway-install kind-phase3-gateway-check kind-phase3-gateway-forward kind-phase3-gateway-remove
.PHONY: kind-phase3-serve-https kind-phase3-check-https
.PHONY: kind-phase3-gateway-deploy kind-phase3-explanation
kind-phase3-explanation: # explain the Phase 3 gateway workflow
	@bash scripts/kind-phase3-explanation.sh
kind-phase3-test: # test the Phase 3 demo manifests
	bash scripts/test-kind-phase3.sh
kind-phase3-deploy: # deploy the Phase 3 demo
	bash scripts/kind-phase3.sh deploy
kind-phase3-check: # verify the Phase 3 demo
	bash scripts/kind-phase3.sh check
kind-phase3-forward: # forward the Phase 3 demo to localhost
	bash scripts/kind-phase3.sh forward
kind-phase3-teardown: # remove Phase 3 demo resources only
	bash scripts/kind-phase3.sh teardown
kind-phase3-gateway-install: # install Envoy and the Phase 3 demo gateway
	bash scripts/kind-phase3.sh gateway-install
kind-phase3-gateway-deploy: # deploy the selected test or QA gateway
	bash scripts/kind-phase3.sh gateway-deploy
kind-phase3-gateway-check: # inspect the Phase 3 gateway
	bash scripts/kind-phase3.sh gateway-check
kind-phase3-gateway-forward: # forward the Phase 3 gateway locally
	bash scripts/kind-phase3.sh gateway-forward
kind-phase3-gateway-remove: # remove only the Phase 3 gateway
	bash scripts/kind-phase3.sh gateway-remove
kind-phase3-serve-https: # serve the demo gateway privately over Tailscale HTTPS
	bash scripts/kind-phase3.sh serve-https
kind-phase3-check-https: # check the demo through Tailscale HTTPS
	bash scripts/kind-phase3.sh check-https


# ==============================
# k0s cluster and environments
# ------------------------------
k0s-cluster-explanation: # explain the k0s cluster workflow
	@bash scripts/k0s-cluster-explanation.sh
k0s-cluster-state: # report the k0s host, binary, service, and cluster read-only
	mise run k0s:cluster:state
k0s-cluster-preflight: # check host, tools, sudo, cgroup, memory, disk, ports
	mise run k0s:cluster:preflight
k0s-cluster-install-tools: # download and verify the pinned k0s binary
	mise run k0s:cluster:install-tools
k0s-cluster-up: # install and start the single-node k0s cluster
	mise run k0s:cluster:up
k0s-cluster-check: # verify the k0s cluster without changing it
	mise run k0s:cluster:check
k0s-cluster-down: # stop, reset, and remove the local k0s kubeconfig
	mise run k0s:cluster:down
k0s-cluster-smoke: # create, check, and delete a disposable k0s cluster
	mise run k0s:cluster:smoke
k0s-verify: # prove the whole path from zero clusters and back
	mise run k0s:verify

k0s-envs-explanation: # explain the k0s environment workflow
	@bash scripts/k0s-envs-explanation.sh
k0s-envs-build: # build the app image and import it into k0s
	mise run k0s:envs:build
k0s-envs-deploy: # deploy dev, test, qa, and prod with two pods each
	mise run k0s:envs:deploy
k0s-envs-check: # verify two Ready pods and Service DNS per environment
	mise run k0s:envs:check
k0s-envs-teardown: # delete only the managed environment namespaces
	mise run k0s:envs:teardown
k0s-test: # test the k0s scripts and manifests without a cluster
	mise run k0s:test
k0s-storage-state: # report the StorageClass, provisioner and claims
	mise run k0s:storage:state
k0s-storage-install: # install the pinned provisioner and default class
	mise run k0s:storage:install
k0s-storage-check: # verify claims are Bound and /global-data is writable
	mise run k0s:storage:check
k0s-storage-teardown: # remove the provisioner and the class only
	mise run k0s:storage:teardown
k0s-storage-test: # test the storage workflow without a cluster
	mise run k0s:storage:test
k0s-storage-install-nfs: # start the NFS stack for ReadWriteMany
	mise run k0s:storage:install-nfs
k0s-storage-check-nfs: # verify the NFS stack read-only
	mise run k0s:storage:check-nfs
k0s-kubeconfig: # write a workstation kubeconfig pointing at the guest
	VM_HOST=$${VM_HOST:?set VM_HOST, see make vm-ip} mise run k0s:kubeconfig
k0s-kubeconfig-test: # test the kubeconfig helper with a stubbed ssh
	mise run k0s:kubeconfig:test

# ==============================
# boot recovery after a host reboot
# ------------------------------
k0s-status-remote: # read the cluster state over ssh, read-only
	VM_HOST=$${VM_HOST:?set VM_HOST, see make vm-ip} mise run k0s:status:remote
k0s-status-remote-explanation: # explain the remote status workflow
	@bash scripts/k0s-status-remote-explanation.sh
k0s-status-remote-test: # test the remote status script with a stubbed ssh
	mise run k0s:status:remote:test

# ==============================
# boot recovery after a host reboot
# ------------------------------
boot-autostart-explanation: # explain the post-reboot review and autostart steps
	@bash scripts/boot-recovery-explanation.sh
boot-state: # report the runtime, linger, the unit, and both clusters
	mise run boot:state
boot-check: # print the post-reboot verdict for both clusters
	mise run boot:check
boot-autostart-enable: # enable the user unit that restores clusters at boot
	mise run boot:autostart:enable
boot-autostart-disable: # disable the autostart unit only
	mise run boot:autostart:disable
boot-autostart-run: # run the unit body now instead of rebooting
	mise run boot:autostart:run
boot-test: # test the boot-recovery scripts without a cluster
	mise run boot:test


# ==============================
# lab VM for the k0s track
# ------------------------------
vm-explanation: # explain the lab VM workflow
	@bash scripts/vm-provision-explanation.sh
vm-state: # report libvirt, the network, the disk, the VM, and its address
	mise run vm:state
vm-preflight: # check every prerequisite for the lab VM
	mise run vm:preflight
vm-user-data: # write the cloud-init file from an SSH public key
	mise run vm:user-data
vm-stage: # copy the cloud image into the libvirt pool and resize it
	mise run vm:stage
vm-create: # create the lab VM with virt-install --import
	mise run vm:create
vm-start: # start an existing VM that is shut off
	mise run vm:start
vm-autostart: # mark the VM to start when the host boots
	mise run vm:autostart
vm-ip: # print the guest IPv4 address
	mise run vm:ip
vm-destroy: # destroy the lab VM and remove its storage
	mise run vm:destroy
vm-test: # test the VM scripts without libvirt or a VM
	mise run vm:test


help: # show available development and kind commands
	@grep -E '^[a-zA-Z0-9_-]+:.*#' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*# "}; {printf "%-24s %s\n", $$1, $$2}'
k0s-rwx-proof: # prove two replicas of an environment share env-data
	VM_HOST=$${VM_HOST:?set VM_HOST, see make vm-ip} mise run k0s:rwx-proof
k0s-rwx-proof-explanation: # explain the RWX proof, read-only
	mise run k0s:rwx-proof:explanation
k0s-rwx-proof-test: # test the RWX proof with a stubbed kubectl
	mise run k0s:rwx-proof:test
k0s-world-data-state: # report the world-data volumes and claims
	mise run k0s:world-data:state
k0s-world-data-install: # create the per-environment world-data volumes
	mise run k0s:world-data:install
k0s-world-data-check: # verify world-data is bound and isolated
	mise run k0s:world-data:check
k0s-world-data-explanation: # explain the world-data workflow, read-only
	mise run k0s:world-data:explanation
k0s-world-data-test: # test the world-data workflow with a stubbed kubectl
	mise run k0s:world-data:test
k0s-rustfs-state: # report the RustFS pod and services
	mise run k0s:rustfs:state
k0s-rustfs-install: # install RustFS and generate its root credentials
	mise run k0s:rustfs:install
k0s-rustfs-check: # verify RustFS is up and refusing anonymous access
	mise run k0s:rustfs:check
k0s-rustfs-explanation: # explain the RustFS workflow, read-only
	mise run k0s:rustfs:explanation
k0s-rustfs-keys: # create the buckets and write-only keys per environment
	mise run k0s:rustfs:keys
k0s-rustfs-verify: # prove each environment key is write-only and scoped
	mise run k0s:rustfs:verify
k0s-rustfs-test: # test the RustFS workflow with a stubbed kubectl
	mise run k0s:rustfs:test
k0s-rustfs-report: # report bytes stored and fill rate per environment
	mise run k0s:rustfs:report
k0s-rustfs-report-explanation: # explain the storage report, read-only
	mise run k0s:rustfs:report:explanation
k0s-rustfs-report-test: # test the storage report with a stubbed kubectl
	mise run k0s:rustfs:report:test
k0s-rustfs-retention: # apply the per-environment object expiry
	mise run k0s:rustfs:retention
k0s-rustfs-serve: # expose the object store over Tailscale TLS
	mise run k0s:rustfs:serve
k0s-rustfs-console: # open the RustFS console through a local port-forward
	mise run k0s:rustfs:console
k0s-rustfs-verify-all: # verify every environment's permission model in one run
	mise run k0s:rustfs:verify-all
