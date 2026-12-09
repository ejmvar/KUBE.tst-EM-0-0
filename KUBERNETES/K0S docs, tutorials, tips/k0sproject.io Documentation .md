---
title: "Documentation"
source: "https://docs.k0sproject.io/stable/"
author:
  - "[[Mirantis]]"
  - "[[Inc.]]"
published:
created: 2026-12-02
description: "Documentation for k0s, the Zero friction Kubernetes distribution."
tags:
  - "clippings"
---
## k0s - The Zero Friction Kubernetes

![k0s-logo-dark](https://docs.k0sproject.io/stable/img/k0s-logo-2025-horizontal-inverted.svg#only-dark) ![k0s-logo-light](https://docs.k0sproject.io/stable/img/k0s-logo-2025-horizontal.svg#only-light)

## Overview

k0s is an open source, all-inclusive Kubernetes distribution, which is configured with all of the features needed to build a Kubernetes cluster and packaged as a single binary for ease of use. Due to its simple design, flexible deployment options and modest system requirements, k0s is well suited for

k0s drastically reduces the complexity of installing and running a CNCF certified Kubernetes distribution. With k0s new clusters can be bootstrapped in minutes and developer friction is reduced to zero. This allows anyone with no special skills or expertise in Kubernetes to easily get started.

k0s is distributed as a single binary with zero host OS dependencies besides the host OS kernel. It works with any Linux without additional software packages or configuration. Any security vulnerabilities or performance issues can be fixed directly in the k0s distribution that makes it extremely straightforward to keep the clusters up-to-date and secure.

## Key Features

- Certified and 100% upstream Kubernetes
- Multiple installation methods: [single-node](https://docs.k0sproject.io/stable/install/), [multi-node](https://docs.k0sproject.io/stable/k0sctl-install/), [airgap](https://docs.k0sproject.io/stable/airgap-install/) and [Docker](https://docs.k0sproject.io/stable/k0s-in-docker/)
- Automatic lifecycle management with k0sctl: [upgrade](https://docs.k0sproject.io/stable/upgrade/), [backup and restore](https://docs.k0sproject.io/stable/backup/)
- Modest [system requirements](https://docs.k0sproject.io/stable/system-requirements/) (1 vCPU, 1 GB RAM)
- Available as a single binary with no [external runtime dependencies](https://docs.k0sproject.io/stable/external-runtime-deps/) besides the kernel
- Flexible deployment options with [control plane isolation](https://docs.k0sproject.io/stable/networking/#controller-worker-communication) as default
- Scalable from a single node to large, [high-available](https://docs.k0sproject.io/stable/high-availability/) clusters
- Supports custom [Container Network Interface (CNI)](https://docs.k0sproject.io/stable/networking/) plugins (Kube-Router is the default, Calico is offered as a preconfigured alternative)
- Supports custom [Container Runtime Interface (CRI)](https://docs.k0sproject.io/stable/runtime/) plugins (containerd is the default)
- Supports all Kubernetes storage options with [Container Storage Interface (CSI)](https://docs.k0sproject.io/stable/storage/)
- Supports a variety of [datastore backends](https://docs.k0sproject.io/stable/configuration/#specstorage): etcd (default for multi-node clusters), SQLite (default for single node clusters), MySQL, and PostgreSQL
- Supports x86-64, ARM64, ARMv7 and RISC-V
- Includes [Konnectivity service](https://docs.k0sproject.io/stable/networking/#controller-worker-communication), CoreDNS and Metrics Server

## Getting Started

- [Quick Start Guide](https://docs.k0sproject.io/stable/install/) for creating a full Kubernetes cluster with a single node.
- [Install using k0sctl](https://docs.k0sproject.io/stable/k0sctl-install/) - Deploy and upgrade multi-node clusters with one command.
- [Run k0s in Docker](https://docs.k0sproject.io/stable/k0s-in-docker/) - Run k0s controllers and workers in containers.

## Demo

![k0s demo](https://docs.k0sproject.io/stable/img/k0s_demo.gif)

## Join the Community

The main community communication channel is [#k0s-users](https://kubernetes.slack.com/archives/C0809EA06QZ) on Kubernetes Slack. There you'll find like-minded people and reach out for assistance and discussions.

We welcome your help in building k0s! If you are interested, we invite you to join the [#k0s-dev](https://kubernetes.slack.com/archives/C07VAPJUECS) channel on Kubernetes Slack and check out the [contributing guidelines](https://docs.k0sproject.io/stable/contributors/).

We also run a [community blog](https://blog.k0sproject.io/) that's open to posts from anyone. Subscribe to its [RSS feed](https://blog.k0sproject.io/index.xml) to stay up to date.

### Community calls

We hold regular community calls. Everyone is welcome to drop by to ask questions, discuss ideas or planned contributions, or just chat:

- Community office hours, Eastern Hemisphere (EMEA-friendly time)
- Community office hours, Western Hemisphere (Americas-friendly time)
- Maintainers call, open to everyone but meant for maintainers to sync up on plans and work

All events are listed in the [k0sproject meeting calendar](https://zoom-lfx.platform.linuxfoundation.org/meetings/k0s?view=month), and the [meeting minutes](https://notes.cncf.io/s/_5FVgysYK) are public.

### Adopters

k0s is used across diverse environments, from small-scale far-edge deployments to large data centers. Share your use case and add yourself to the list of [adopters](https://docs.k0sproject.io/stable/adopters/).

## Commercial Support

[Mirantis](https://www.mirantis.com/software/k0s/) offers technical support, professional services and training for k0s. The support subscriptions include, for example, prioritized support (Phone, Web, Email) and access to verified extensions on top of your k0s cluster.

For any k0s inquiries, please contact us via email [info@k0sproject.io](mailto:info@k0sproject.io).

## Motivation

*We have seen a gap between the host OS and Kubernetes that runs on top of it: How to ensure they work together as they are upgraded independent from each other? Who is responsible for vulnerabilities or performance issues originating from the host OS that affect the K8S on top?*

**→** k0s is fully self contained. It’s distributed as a single binary with no host OS deps besides the kernel. Any vulnerability or perf issues may be fixed in k0s Kubernetes.

*We have seen Kubernetes with cumbersome lifecycle management, high minimum system requirements, weird host OS and infra restrictions, and/or need to use different distros to meet different use cases.*

**→** k0s is designed to be lightweight at its core. It comes with a tool to automate cluster lifecycle management. It works on any host OS and infrastructure, and may be extended to work with any use cases such as edge, IoT, telco, public clouds, private data centers, and hybrid & hyper converged cloud applications without sacrificing the pure Kubernetes compliance or amazing developer experience.

## Scope

While some Kubernetes distros package everything and the kitchen sink, k0s tries to minimize the amount of "add-ons" to bundle in. Instead, we aim to provide a robust and versatile "base" for running Kubernetes in various setups. Of course we will provide some ways to easily control and setup various "add-ons", but we will not bundle many of those into k0s itself. There are a couple of reasons why we think this is the correct way:

- Many of the addons such as ingresses, service meshes, storage etc. are VERY opinionated. We try to build this base with fewer opinions.:D
- Keeping up with the upstream releases with many external addons is very maintenance heavy. Shipping with old versions does not make much sense either.

With strong enough arguments we might take in new addons, but in general those should be something that are essential for the "core" of k0s.