#!/bin/bash

CLUSTER="test-0"
CLUSTER="em-test-0-0"
NS=base-back-front
NS=em-demo
CONTEXT=kind-em-test-0-0
CONTEXT=kind-test-0
m=$(
  cat <<LLLL
kind get clusters

#kubectl get namespaces
kubectl cluster-info 
kubectl config get-contexts

kubectl cluster-info --context ${CONTEXT}
kubectl get nodes -o wide
kubectl get pods -A
kubectl get storageclass
kubectl version


kind get clusters
kind get nodes -A

LLLL
)
while IFS= read -r c; do
  echo "# ### ------------------------------: $c ------------------------------"
  [[ -z $c ]] && continue
  bash -c "$c"
done <<<"$m"
