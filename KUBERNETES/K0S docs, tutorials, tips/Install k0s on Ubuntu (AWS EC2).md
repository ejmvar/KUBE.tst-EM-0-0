---
title: "Install k0s on Ubuntu (AWS EC2)"
source: "https://medium.com/@vijaygiduthuri67/install-k0s-on-ubuntu-aws-ec2-25611a99054a"
author:
  - "[[vijay giduthuri]]"
published: 2026-10-19
created: 2026-12-02
description: "More"
tags:
  - "clippings"
---
![](https://miro.medium.com/v2/resize:fit:1400/format:webp/0*IxgNiZdH2vBvs1La)

> **What k0s actually is**

k0s is a Kubernetes distribution from Mirantis. It’s pronounced “k-zero-s,” and its tagline is “the zero friction Kubernetes.”

Two things make it distinctive.

**First: it has no dependencies at all.** One binary file. No container runtime to install first. No kernel modules to load. No package repositories to add. You download a single file and run it, and that’s genuinely the whole story.

**Second — and this is the interesting one — it ships almost nothing.**

No ingress controller. No load balancer. No storage system. You get core Kubernetes and that’s it. Everything else is your decision.

Coming from k3s, which hands you a working stack the moment it starts, this felt like a downgrade at first. By the end of the afternoon I’d changed my mind entirely.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **What you need**

One machine. I used an AWS EC2 instance — a `t3.small` with 2 CPUs and 2 GB of memory, running Ubuntu.

That’s a genuinely small server. k0s will run in about 1 GB if pushed.

Avoid `t2` instances. They’re “burstable,” which means after you use a certain amount of CPU they throttle you down to 40% and keep you there. Kubernetes uses a small amount of CPU constantly, so it never stops draining that allowance. `t3` instances cost the same and don’t behave that way.

For the firewall, you only need three things open: port 22 for SSH, port 6443 for the Kubernetes API, and the 30000–32767 range if you want to reach applications. There’s no port 80 or 443 yet, because there’s no ingress controller — which is the whole point.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **Preparing the machine**

```md
sudo apt-get update && sudo apt-get upgrade -y

sudo hostnamectl set-hostname k0s-node
echo "127.0.0.1 k0s-node" | sudo tee -a /etc/hosts

sudo swapoff -a && sudo sed -i '/ swap / s/^/#/' /etc/fstab
sudo ufw disable
```

Four things: update the system, name the machine, turn off swap, turn off the local firewall.

The hostname becomes the machine’s name inside Kubernetes, so set it before installing — changing it later leaves a confused cluster looking for a machine that no longer answers to that name.

That `127.0.0.1` is loopback, meaning “this machine.” It’s not your server’s IP address and you shouldn’t replace it with one. It’s there so the machine can look up its own name.

Swap gets turned off because Kubernetes promises applications a certain amount of memory, and that promise only means something if it’s real memory. If Linux quietly moves an application to disk, it’s technically within its limit while running a hundred times slower, and nothing notices.

The local firewall goes because it controls the same underlying system Kubernetes uses to route traffic between containers. They overwrite each other’s rules and you get networking that works intermittently.

**And that’s the entire preparation.** k0s handles its own kernel modules and system settings. Most Kubernetes installs want a longer checklist here.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **Getting the server’s addresses**

```md
TOKEN=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 21600" 2>/dev/null)
PUBLIC_IP=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/public-ipv4)
PRIVATE_IP=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/local-ipv4)

echo "Public:  $PUBLIC_IP"
echo "Private: $PRIVATE_IP"
```

That strange address, `169.254.169.254`, is a special one that every AWS server can use to ask questions about itself. It’s identical on every instance, so this snippet needs no editing.

We need both addresses for the next part. Check they both printed real numbers before continuing.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **Downloading k0s**

```md
curl -sSLf https://get.k0s.sh | sudo sh
k0s version
```

This downloads one file to `/usr/local/bin/k0s`.

**It doesn’t install anything. It doesn’t start anything.**

This caught me out. With most Kubernetes distributions, that one command gives you a running cluster. k0s deliberately splits the job into three separate steps: download, install, start.

It felt fussy at first. It makes sense when you think about automation or air-gapped environments, where you might download the binary in one place and install it somewhere else entirely.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **The step I now think every tool should have**

```md
sudo k0s sysinfo
```

This checks whether your machine can actually run Kubernetes, *before* you try.

It looks at your kernel version, your memory, your disk space, whether control groups are set up properly, whether a long list of kernel features are compiled in, and whether the required executables exist.

Every line comes back `pass` or `fail`:

```md
Total memory: 3.7 GiB (pass)
File system of /var/lib/k0s: ext4 (pass)
Disk space available for /var/lib/k0s: 24.3 GiB (pass)
Control Groups: version 2 (pass)
  cgroup controller "cpu": available (pass)
  cgroup controller "memory": available (pass)
...
```

I’ve spent genuinely frustrating hours debugging failed Kubernetes installs that turned out to be a missing kernel module or a cgroups configuration problem. Having a command that just *tells you* before you start is a small thing that saves a disproportionate amount of time.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **The configuration file**

This is where you tell k0s which addresses it should answer to.

```md
sudo mkdir -p /etc/k0s

sudo tee /etc/k0s/k0s.yaml > /dev/null <<EOF
apiVersion: k0s.k0sproject.io/v1beta1
kind: ClusterConfig
metadata:
  name: k0s
spec:
  api:
    address: ${PRIVATE_IP}
    sans:
      - ${PRIVATE_IP}
      - ${PUBLIC_IP}
      - k0s-node
      - 127.0.0.1
  network:
    provider: kuberouter
    podCIDR: 10.244.0.0/16
    serviceCIDR: 10.96.0.0/12
  telemetry:
    enabled: false
EOF

cat /etc/k0s/k0s.yaml
```

The important part is `sans`.

Kubernetes creates a security certificate for itself, and that certificate lists which addresses it’s allowed to be contacted on — a bit like a passport listing valid names. Connect using an address that isn’t on the list, and the connection gets rejected as a possible impersonation attempt.

So the private address goes in (that’s how things inside AWS reach it) and the public address goes in (that’s how I reach it from my laptop). Leave one out and you get:

```md
x509: certificate is valid for 10.0.7.119, not 44.222.162.63
```

One thing worth noticing: those network ranges, `10.244.0.0/16` and `10.96.0.0/12`, are the **standard Kubernetes defaults**. k3s uses different ones. It’s a small signal of k0s’s general approach — stay close to upstream, don’t invent your own conventions.

You can check the file is valid before using it:

```md
sudo k0s config validate -c /etc/k0s/k0s.yaml
```

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **The flag you cannot forget**

```md
sudo k0s install controller --single -c /etc/k0s/k0s.yaml
```

That `--single` is doing something important, and it reveals how k0s thinks.

**By default, a k0s controller refuses to run your applications.** It runs the Kubernetes control plane — the parts that make decisions — and nothing else. Your containers go on separate worker machines.

That’s how production clusters are usually laid out, and for good reason: you don’t want an application having a bad day and starving the control plane of CPU.

But on a single machine there are no separate workers. `--single` tells k0s “this one machine does both jobs.”

**Forget this flag and you get something genuinely confusing.** The install succeeds. The service starts. `kubectl` connects and works. And `kubectl get nodes` returns an empty list — because a plain controller isn’t a Kubernetes node at all, so there’s nowhere for anything to run.

Nothing errors. Nothing warns you. Your pods just sit there forever, waiting for a machine that doesn’t exist.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **Starting it — and the error that wasn’t**

```md
sudo k0s start
```

Then, immediately:

```md
sudo k0s status
```
```c
Error: can't get "status" via "/run/k0s/status.sock":
no such file or directory
```

This is where I decided something had gone wrong.

What’s actually happening: `k0s start` tells systemd to start the service and returns instantly. But k0s takes about a minute to generate its certificates, start the control plane, and get everything running. The status socket — a little file that lets you query it — isn’t created until it’s ready.

**So the error means “not finished starting yet,” not “broken.”** The message gives you no hint of that.

Here’s how to wait properly:

```md
until sudo k0s status 2>/dev/null; do echo "waiting for k0s..."; sleep 5; done
```

That just keeps checking until it works. After a minute:

```md
Version: v1.36.4+k0s.1
Process ID: 27600
Role: controller
Workloads: true
SingleNode: true
Kube-api probing successful: true
```

`Workloads: true` and `SingleNode: true` confirm that `--single` did its job.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **The logs that look like a disaster**

While I was convinced something had broken, I went digging through the logs. What I found did not reassure me:

```md
plugin type="bridge" failed (add): no IP ranges specified
Failed to create sandbox for pod ... CreatePodSandboxError
```
```c
v1beta1.metrics.k8s.io failed with: connect: connection refused
Error updating APIService "v1beta1.metrics.k8s.io":
  503 service unavailable
```

Pages of it. Red text everywhere.

**Every bit of it was normal.**

The first set happens because containerd tried to start pods before the networking plugin had finished writing its configuration file. It retried twelve seconds later and succeeded. If you read further down the log, you can watch exactly that happen.

The second set is the Kubernetes API registering the metrics system before the metrics server was listening. It resolved itself thirty seconds later with a cheerful `Adding GroupVersion metrics.k8s.io v1beta1 to ResourceManager`.

There’s also a `Warning: v1 Endpoints is deprecated` that repeats every two minutes forever and means nothing at all.

k0s logs at a high level of detail by default, which means a completely healthy startup produces output that looks alarming. If you’re coming from something quieter, it’s genuinely unsettling the first time.

The lesson I took: **check whether it’s actually working before you debug the logs.** I’d have saved myself twenty minutes by running `systemctl status` first, which plainly said `Active: running`.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **One more thing that isn’t included**

```md
kubectl get nodes
```
```c
Command 'kubectl' not found
```

k0s doesn’t install `kubectl` for you either.

It does bundle it as a sub-command — `sudo k0s kubectl get nodes` works immediately — but needing `sudo` for every single command gets old fast.

So install the real one, matched to your cluster’s version:

```md
K0S_VERSION=$(k0s version | cut -d'+' -f1)

curl -LO "https://dl.k8s.io/release/${K0S_VERSION}/bin/linux/amd64/kubectl"
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
rm kubectl
```

That first line reads your k0s version and uses it, so the two can’t drift apart. Kubernetes only supports a difference of one minor version between the command-line tool and the cluster, and mismatches cause odd, hard-to-attribute problems.

Then set up the credentials:

```md
mkdir -p ~/.kube
sudo k0s kubeconfig admin > ~/.kube/config
chmod 600 ~/.kube/config
```

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **Finally, a working cluster**

```md
kubectl get nodes
```
```c
NAME       STATUS   ROLES           AGE   VERSION
k0s-node   Ready    control-plane   2m    v1.36.4+k0s
```
```c
kubectl get pods -A
```

And here’s where k0s’s philosophy becomes visible:

```md
coredns-54f859f7dc-7lhs2            1/1   Running
konnectivity-agent-xxxxx            1/1   Running
kube-proxy-7ljfk                    1/1   Running
kube-router-jx5pf                   1/1   Running
metrics-server-57d754cb45-9hwtv     1/1   Running
```

**Five things.** That’s the entire cluster.

DNS so containers can find each other. A network plugin. Service routing. A metrics collector. And `konnectivity`, which is a secure tunnel between the control plane and the machines running your containers — it means the control plane doesn’t need direct network access to them, which matters when they’re on different networks.

That’s it. No web traffic router. No load balancer. No storage system.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **The part that changed my mind**

I’d been slightly annoyed at how much k0s left out. Then I tried two things.

**Asking for storage**

```md
kubectl get storageclass
```
```c
No resources found
```

Nothing. So I created a storage request anyway:

```md
kubectl apply -f - <<EOF
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: test-pvc
spec:
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 1Gi
EOF

kubectl describe pvc test-pvc
```

It sat there as `Pending`, and told me exactly why:

```md
no persistent volumes available for this claim and no storage class is set
```

Clear, honest, and unambiguous.

Here’s why that matters to me. On my previous cluster, which bundled a storage system, that same request would have succeeded instantly. Great — except that storage writes to the local disk of whatever machine the container happened to land on. Which works perfectly on one machine, and becomes a quiet data-loss risk the moment you add a second.

I didn’t find that out from a warning. I found it out by reading documentation afterwards.

**k0s refused to do something that looked convenient and was actually a trap.** It made me choose, and in choosing I had to understand what I was choosing.

**Asking for a load balancer**

```md
kubectl expose deployment web --port=80 --type=LoadBalancer
kubectl get svc
```
```c
NAME   TYPE           EXTERNAL-IP   PORT(S)
web    LoadBalancer   <pending>     80:31234/TCP
```

`<pending>`, and it will stay that way forever.

That’s correct behaviour, incidentally. `LoadBalancer` is a *request* to a cloud provider, and nothing here is listening for it. Kubernetes isn’t broken — there’s just no answer coming.

So you use a NodePort instead, or install a load balancer yourself if you want one.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **Adding things back**

Everything k0s leaves out, you can install in a single command. For storage:

```md
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/master/deploy/local-path-storage.yaml

kubectl patch storageclass local-path \
  -p '{"metadata": {"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
```

For a web traffic router:

```md
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/baremetal/deploy.yaml
```

Three extra steps, roughly, to get what a batteries-included distribution gives you for free.

But I now knew what each one was, why it was there, and what its limitations were. On my previous cluster I’d had the same things running for two weeks without being able to tell you confidently what any of them did.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **So who is this for?**

**k0s suits you if** you want a cluster with no surprises in it, you’re deploying somewhere with no internet access, you’d rather choose your own ingress and storage than remove someone else’s, or you’re planning multiple machines — k0s has a companion tool called `k0sctl` that builds an entire cluster from one configuration file over SSH, which is genuinely excellent.

**Something with batteries included suits you better if** you want a working web-facing application in the next ten minutes, you’re on a very small machine, or the bundled components are what you’d have installed anyway. There’s no shame in that; most of the time it’s the right call.

**A managed service suits you if** you’d rather pay someone else to run the control plane and never think about upgrades.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **What I’d tell myself before starting**

**Run** `**k0s sysinfo**` **first.** It takes two seconds and catches problems before they become mysteries.

**Don’t forget** `**--single**`**.** The failure mode is a cluster with zero nodes and no error message.

`**k0s start**` **returns before it’s ready.** Wait in a loop rather than assuming the first status error means failure.

**The startup logs look terrible and are fine.** Check `systemctl status` before you start reading error text.

**It doesn’t install** `**kubectl**`**.** Install it yourself, matched to your cluster version.

**Changing the config means starting over.** k0s reads the configuration file at install time, not at start time, so editing it and restarting does nothing. You need to reset and reinstall.

— — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — — —

> **References**

- [k0s documentation](https://docs.k0sproject.io/)
- [Configuration reference](https://docs.k0sproject.io/stable/configuration/)
- [k0sctl — building multi-node clusters](https://github.com/k0sproject/k0sctl)
- [Backup and restore](https://docs.k0sproject.io/stable/backup/)
- *Tested with k0s v1.36.4 on Ubuntu 26.04, AWS EC2*
- *If this saved you from debugging a healthy cluster, a clap helps other people find it. Next: multi-node with k0sctl, which builds three machines from one YAML file without ever logging into them.*