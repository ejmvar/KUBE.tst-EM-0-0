---
title: "Quick Start Guide"
source: "https://docs.k0sproject.io/stable/install/"
author:
  - "[[Mirantis]]"
  - "[[Inc.]]"
published:
created: 2026-12-02
description: "Documentation for k0s, the Zero friction Kubernetes distribution."
tags:
  - "clippings"
---
Completing this Quick Start results in a single-node Kubernetes cluster that incorporates both the controller and worker roles. This setup is ideal for environments that don't require high availability or multiple nodes.

## Prerequisites

**Note**: Before proceeding, make sure to review the [System Requirements](https://docs.k0sproject.io/stable/system-requirements/).

The following steps work on every typical Linux distribution that uses either systemd or OpenRC as its init system.

## Install k0s

1. Download k0s

	Run the k0s download script to download the latest stable version of k0s and make it executable from /usr/local/bin/k0s.

	```js
	curl --proto '=https' --tlsv1.2 -sSf https://get.k0s.sh | sudo sh
	```

	Alternatively, download it from the [k0s releases page](https://github.com/k0sproject/k0s/releases/latest). This approach is required in air gapped environments.
2. Install k0s as a service

	The `k0s install` sub-command installs k0s as a system service on a host that is running one of the supported init systems: systemd or OpenRC. You can execute the install for workers, controllers or single node (controller+worker) instances.

	Run the following command to install a single node k0s that includes the controller and worker functions with the default configuration:

	```js
	sudo k0s install controller --single
	```

	**Note**: The `--single` option disables features needed for multi-node clusters, so the cluster cannot be extended. To retain the ability to expand the cluster in the future, use:

	```js
	sudo k0s install controller --enable-worker --no-taints
	```

	The `k0s install controller` sub-command accepts the same flags and parameters as the `k0s controller`. Refer to [manual install](https://docs.k0sproject.io/stable/k0s-multi-node/#install-k0s) for a custom config file example.

	It is possible to set environment variables with the install command:

	```js
	sudo k0s install controller -e ETCD_UNSUPPORTED_ARCH=arm
	```

	The system service can be reinstalled with the `--force` flag:

	```js
	sudo k0s install controller --single --force
	sudo systemctl daemon-reload
	```

	If you need to reinstall and immediately start the service, combine `--force` with `--start`:

	```js
	sudo k0s install controller --single --force --start
	```

	When used with `--start`, the `--force` flag will also restart an already running service.
3. Start k0s as a service

	To start the k0s service, run:

	```js
	sudo k0s start
	```

	Alternatively, both steps can be combined by using the `--start` flag with the install command:

	```js
	sudo k0s install controller --single --start
	```

	The k0s service will start automatically after the node restart.

	A minute or two typically passes before the node is ready to deploy applications.
4. Check service, logs and k0s status

	Run the following command to check the k0s instance status:

	```js
	$ sudo k0s status
	Version: v1.37.2+k0s.1
	Process ID: 436
	Role: controller
	Workloads: true
	Init System: linux-systemd
	```
5. Access the cluster using kubectl

	**Note**: k0s embeds the Kubernetes command-line tool *kubectl*.

	Use kubectl to deploy applications or check node status:

	```js
	$ sudo k0s kubectl get nodes
	NAME   STATUS   ROLES    AGE    VERSION
	k0s    Ready    <none>   4m6s   v1.37.2+k0s
	```

## Uninstall k0s

The removal of k0s is a two-step process.

1. Stop the service.

	```js
	sudo k0s stop
	```
2. Execute the `k0s reset` command.

	The `k0s reset` command cleans up the installed system service, data directories, containers, mounts and network namespaces.

	```js
	sudo k0s reset
	```
3. Reboot the system.

	A few small k0s fragments persist even after the reset, such as iptables rules. Reboot the machine after running `k0s reset`.

## Next Steps

- [Install using k0sctl](https://docs.k0sproject.io/stable/k0sctl-install/): Deploy multi-node clusters using just one command
- [Manual Install](https://docs.k0sproject.io/stable/k0s-multi-node/): (Advanced) Manually deploy multi-node clusters
- [Control plane configuration options](https://docs.k0sproject.io/stable/configuration/): Networking and data store configuration
- [Worker node configuration options](https://docs.k0sproject.io/stable/worker-node-config/): Node labels and kubelet arguments
- [Support for cloud providers](https://docs.k0sproject.io/stable/cloud-providers/): Load balancer or storage configuration
- [Installing the Traefik Ingress Controller](https://docs.k0sproject.io/stable/examples/traefik-ingress/): Ingress deployment information
- [Air gapped/offline installation](https://docs.k0sproject.io/stable/airgap-install/): Air gaped deployment