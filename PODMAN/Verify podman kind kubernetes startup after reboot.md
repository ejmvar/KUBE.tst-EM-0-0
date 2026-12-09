---
title: "Verify podman kind kubernetes startup after reboot"
source: "https://claude.ai/chat/05dc974f-783f-469d-b3d6-9d7011caec22"
author:
published: 2026-11-20
created: 2026-11-30
description: "Claude conversation with 1 messages"
tags:
  - "clippings"
---


## Navigation

[

Claude

](/new)

[NewCtrl+Shift+O](/new)

SearchCtrl+Shift+K

[Projects](/projects)

[Artifacts](/artifacts)[CodeUpgrade](/upgrade?feature=code&returnTo=%2Fcode)[Plugins](/plugins)

### Pinned

Drag to pin

### Chats and tasks



[Kubernetes cluster management tools](/chat/e8d7974f-1a12-48ff-ae28-c804dee86144)



[Redundant Kubernetes infrastructure planning](/chat/1f900ed5-cf3b-4dcb-ad02-d8f1ac14179a)



[Verify podman kind kubernetes startup after reboot](/chat/05dc974f-783f-469d-b3d6-9d7011caec22)



[Local Kubernetes Postgres HA setup](/chat/7dc682d3-2be8-4623-91a6-6e55937c8c77)



[DIY magnetic alarm circuit design](/chat/681779f1-b692-4faa-980d-61e3bcee3e59)



[How compound interest works](/chat/86c6854b-b4dd-4c25-8c1b-4dddc624a1e8)



[Untitled](/chat/831ac353-2ea2-44fe-b164-e1abe53252c4)



[Create refactoring plans](/chat/ca5ed27a-7976-4b2e-a9ec-ca722c390181)



View all

Sessions you start will show up here

EEduardo·Free

[](/downloads)

## Verify podman kind kubernetes startup after reboot



Free plan

[Upgrade](/upgrade?from=header_pill_plans)

Share

Use the up and down arrow keys to move between messages.

### You said: i have a podman/kind/kubernetes infrastructure.

i have a podman/kind/kubernetes infrastructure.  
how i can verify it starts after power reboot

Nov 20

### Claude responded: 1.

Checking whether kind's node containers restart with podman

### 1\. Know what should happen at boot

Kind nodes are just Podman containers. By default they are created with a restart policy that does **not** bring them back after a reboot, so out of the box the cluster usually stays down. Whether you rely on the automatic path or a custom service, the setup needs these pieces:



bash

```bash
# Restart policy on the node containers
podman update --restart=always $(podman ps -aq --filter label=io.x-k8s.kind.cluster)

# Service that restarts "always" containers at boot
systemctl enable podman-restart.service          # rootful
systemctl --user enable podman-restart.service   # rootless

# Rootless only: let your user's services run without logging in
loginctl enable-linger $USER
```

Check the current state:



bash

```bash
podman inspect -f '{{.Name}} {{.HostConfig.RestartPolicy.Name}}' $(podman ps -aq)
systemctl is-enabled podman-restart.service   # add --user if rootless
loginctl show-user $USER | grep Linger        # rootless
```

### 2\. Test it for real

The only convincing test is an actual reboot (or a power cut if that’s what you care about):



bash

```bash
sudo systemctl reboot
```

Don’t log in right away if you’re testing rootless. Wait a minute or two, then SSH in, because linger should have started things before any login.

### 3\. Verification checklist after boot



bash

```bash
# Containers up?
podman ps -a --format '{{.Names}}  {{.Status}}'

# API server reachable?
kubectl cluster-info
kubectl get nodes                 # all Ready

# System components healthy?
kubectl get pods -A               # kube-system, CNI, coredns Running
kubectl get --raw='/readyz?verbose' | tail -5

# Your workloads back?
kubectl get deploy,sts,ds -A
kubectl get pvc -A                # volumes still Bound
```

Optionally, check the boot logs to see what started and when:



bash

```bash
journalctl -b -u podman-restart.service
uptime
```

### 4\. Common failure points

- **Nodes in `Exited` state:** restart policy or `podman-restart.service` is missing, or linger isn’t enabled (rootless).
- **`kubectl` can’t connect:** the control-plane port mapping or the kubeconfig no longer matches, so check `podman port <cluster>-control-plane`.
- **Nodes `NotReady`:** the CNI or kubelet is still starting, so wait a couple of minutes and check `kubectl describe node`.
- **Wrong start order:** the control-plane container must be up before the workers, and the workers sometimes need a manual `podman start`.
- **Stateful data lost:** kind’s default storage lives inside the node containers, so use `extraMounts` for anything you need to survive cluster recreation.

If it still doesn’t come up cleanly, a small systemd unit that runs `podman start <cluster>-control-plane <cluster>-worker...` at boot is the most reliable fallback.

If you tell me whether it’s rootful or rootless, and your OS, I can give you exact unit files or a one-shot verification script.

Nov 20



Write a message…

  









[Claude is AI and can make mistakes. Please double-check responses.](https://support.claude.com/articles/8525154-claude-is-providing-incorrect-or-misleading-responses-what-s-going-on)

Sonnet 5.5 Medium

<iframe height="1" width="1" style="position: absolute; top: 0px; left: 0px; border: medium; visibility: hidden;"></iframe>