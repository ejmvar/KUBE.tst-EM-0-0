---
title: "Setup k0s cluster (small sized kubernetes)"
source: "https://medium.com/@PlatformEnthusiast/setup-k0s-cluster-small-sized-kubernetes-d5e107fd4efe"
author:
  - "[[The Platform Enthusiast]]"
published: 2025-12-21
created: 2026-12-02
description: "More"
tags:
  - "clippings"
---
in this post, we will explain about k0s one of minimum sized kubernetes and basic how to set it up for minimum sized cluster consists of 1 control plane and 1 worker node. k0s is an open-source, all-inclusive Kubernetes distribution that comes with everything needed to build a Kubernetes cluster. It’s packaged as a single binary for easy use. With its simple design, flexible deployment options, and modest system requirements, k0s works well for Any cloud, bare metal and edge/IoT. The k0s comes as an alternative to k8s who need bigger specification to run. It also has similar usage with k3s. both can be run with small compute and ram

Before begin, we need to have server with this specs:

1. Two Ubuntu server 1 vCPU dan 1 GB (one for control plane & the other for worker node)
2. Storage 8 GB for each server (recommended space, can be lower <1.7 GB)
3. One will be the controller, one the worker
4. SSH access and `sudo` privileges on both
5. Basic understanding of Linux CLI

There is two approach to install k0s, in this post we will use the easiest method to install k0s and join one node as worker creating simple kubernetes cluster.

![](https://miro.medium.com/v2/resize:fit:1400/format:webp/1*7h-SZcLs_9mw6v-_fUobRw.png)

k0s: [https://www.cncf.io/projects/k0s/](https://www.cncf.io/projects/k0s/)

> *With just two Ubuntu servers and k0s, it is possible to run a compact Kubernetes cluster suitable for learning, testing workloads, or small internal tools. From here, additional nodes, storage, and ingress can be added to grow the cluster as needed.*

## Step by step installation:

Step-1: download k0s from source, by default we will download the latest version. which on this date is **v1.34.2+k0s.0**

```c
curl --proto '=https' --tlsv1.2 -sSf https://get.k0s.sh | sudo sh
```

To download specific version from k0s use this command

```c
curl --proto '=https' --tlsv1.2 -sSf https://get.k0s.sh | sudo K0S_VERSION={version} sh
```

Step-2: continue to install k0s as service. use the — single option to install disable feature to create k0s cluster

```c
for single setup:
sudo k0s install controller --single

for cluster setup:
sudo k0s install controller --enable-worker --no-taints
```

Step-3: start k0s service

```c
sudo k0s start
```

Step-4: check status of k0s service

```c
sudo k0s status
```

the expected output will be as follows

![](https://miro.medium.com/v2/resize:fit:1292/format:webp/1*n0Ybu9qXRBiRDlAo4wc2iA.png)

k0s status ouput

Step-5: access k0s service, to see k0s member. the expected output there will be only one control plane running

```c
sudo k0s kubectl get nodes
```
![](https://miro.medium.com/v2/resize:fit:1400/format:webp/1*EUBgi2KytgZwOJyiXkQ3Bg.png)

check status of control plane nodes

Step-6: join worker node to create a cluster, before that you need to generate token for worker node. after that copy the output and paste it as files called “token-file” in worker node.

```c
sudo k0s token create --role=worker --expiry=100h
```

Step-7: go to worker node, before join cluster download k0s first then continue execute join command

```c
Download k0s:
curl --proto '=https' --tlsv1.2 -sSf [https://get.k0s.sh](https://get.k0s.sh/) | sudo sh

Join worker node:
sudo k0s install worker --token-file token-file

Start k0s service:
sudo k0s start

Check status of k0s
sudo k0s status
```

The expected output of k0s status:

![](https://miro.medium.com/v2/resize:fit:1100/format:webp/1*rEADB12bGoj4vik4u2uywA.png)

k0s status

![](https://miro.medium.com/v2/resize:fit:1400/format:webp/1*Tuaj70kMEhfyD1UZYkT6tw.png)

k0s get nodes

After follow this step, finally have create k0s cluster in ubuntu server. to set alias for “kubectl” command follow this step:

```c
open file:
nano ~/.bash_aliases

add this text:
alias kubectl='sudo k0s kubectl'

apply changes:
source ~/.bash_aliases
```

(optional) in case, encounter issues. this command will be useful for debugging

```c
# k0s Controller Logs
**View controller logs:**

sudo journalctl -u k0scontroller

**Follow controller logs in real-time:**

sudo journalctl -u k0scontroller -f

**Show last 100 lines of controller logs:**

sudo journalctl -u k0scontroller -n 100

**Show controller logs from the last hour:**

sudo journalctl -u k0scontroller --since "1 hour ago"

# k0s Worker Logs

**View worker logs:**

sudo journalctl -u k0sworker

**Follow worker logs in real-time:**

sudo journalctl -u k0sworker -f

**Filter worker logs for kubelet component:**

sudo journalctl -u k0sworker | grep component=kubelet

# k0s Service Status

**Check k0s status (role, PID, version, kubeconfig path):**

sudo k0s status

**Check systemd service status (controller):**

sudo systemctl status k0scontroller

**Check systemd service status (worker):**

sudo systemctl status k0sworker

# Cluster/Node Debug

**List nodes:**

sudo k0s kubectl get nodes

**List all pods in all namespaces:**

sudo k0s kubectl get pods --all-namespaces

**Describe a pod:**

sudo k0s kubectl describe pod <pod-name>

**Describe a node:**

sudo k0s kubectl describe node <node-name>

# Pod/Container Logs

**View logs for a pod:**

sudo k0s kubectl logs <pod-name>

**View logs for a pod in a specific namespace:**

sudo k0s kubectl logs -n <namespace> <pod-name>

**Follow pod logs in real-time:**

sudo k0s kubectl logs -f <pod-name>

**View pod logs with timestamps:**

sudo k0s kubectl logs --timestamps <pod-name>

**View logs from previous crashed container instance:**

sudo k0s kubectl logs --previous <pod-name>
```

References:  
[https://docs.k0sproject.io/stable/](https://docs.k0sproject.io/stable/)