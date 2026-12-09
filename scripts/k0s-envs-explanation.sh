#!/usr/bin/env bash
cat <<'TEXT'
Objective: run the application in four environment namespaces on the k0s cluster,
with exactly two pods in each, and verify it through the cluster network.

The environments come from K0S_ENVIRONMENTS (default: dev test qa prod) and each
namespace is em-<environment>. The manifests are k0s/base plus one overlay per
environment under k0s/overlays/.

1. Import the application image: mise run k0s:envs:build
   Builds localhost/joke-app:<tag> from k0s/base/backend.yaml when the image engine
   does not have it, saves a docker archive, imports it with
   "sudo k0s ctr images import", and lists it back from containerd.
   Success: "Image imported into the k0s containerd".
   Failure: no cluster, no image engine, or the image is absent after import.
2. Deploy the environments: mise run k0s:envs:deploy
   For each environment it creates the namespace with the label
   k0s.kubernetes-lab.io/managed=<environment> when absent, refuses to touch a
   namespace without that label, applies k0s/overlays/<environment>, and waits for
   the joke-app rollout.
   Success: one "Rolled out em-<environment>" line per environment.
   Failure: a rollout that does not finish; the pod events name the cause
   (missing image or an unready node).
3. Verify the environments: mise run k0s:envs:check
   Per namespace: rollout complete, 2 desired replicas, 2 ready replicas, exactly 2
   Ready pods, exactly 2 Service endpoints, and cluster DNS answers /health with
   "Ok" from a pod in that same namespace.
   Success: "em-<environment> check passed" for each environment, then one summary.
   Failure: reports the missing replicas, endpoints, or the unexpected HTTP body.
4. Remove them: mise run k0s:envs:teardown
   Deletes only namespaces carrying the managed label and waits for their removal.
   Success: "Removed namespace em-<environment>" for each environment.
   Failure: an unmanaged namespace with the same name; nothing is deleted.
   The cluster itself stays up; use k0s:cluster:down for that.

Make and Just expose the same actions with hyphens: k0s-envs-build,
k0s-envs-deploy, k0s-envs-check, k0s-envs-teardown.
TEXT