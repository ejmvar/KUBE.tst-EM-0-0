---
title:
source: "https://chatbot.app/chats/ZDKkt896oVEaAkjzXZGV?model=claude-5.5-sonnet"
author:
published: 2026-12-01
created: 2026-12-01
description:
tags:
  - "clippings"
---
1.Check prerequisites: In the correct tailnet, enable MagicDNS and HTTPS certificates. The cluster host needs a tagged Tailscale identity, and client access policy must allow the Services on TCP 443. give me detailed steps to set this on terminal and tailscale. guide me through menus and commands i need a guide for user/operator to reproduce these steps whit minimal knowledge

Dec 1, 6:47 PM

To enable MagicDNS, HTTPS certificates, and configure your cluster host with tagged identities and ACLs, follow these steps using the Tailscale admin console and the terminal on your cluster host.

### 1\. Enable MagicDNS and HTTPS Certificates

These settings are managed in the Tailscale web console.

1. Log in to your console.tailscale.com.
2. Navigate to the **DNS** page. tailscale.com
3. Under **MagicDNS**, click **Enable MagicDNS** if it is not already active. tailscale.com
4. Scroll down to the **HTTPS Certificates** section and click **Enable HTTPS**. tailscale.com

### 2\. Configure Tagged Tailscale Identity

Tags allow you to manage device permissions using policies rather than individual user accounts.

#### In the Web Console:

1. Navigate to the **Access Control** page to define your tags.
2. In the `tagOwners` section of your ACL policy, ensure your user account has permission to apply tags.

#### On the Cluster Host (Terminal):

You must associate your host with a tag. Run the following command on your cluster host:

```bash
sudo tailscale set --advertise-tags=tag:your-tag-name
```

*Replace `tag:your-tag-name` with the specific tag you have defined for your cluster nodes (e.g., `tag:cluster-node`).*

### 3\. Configure Client Access Policy (ACLs)

You need to create a rule in the **Access Control** policy file that allows clients to access your tagged service on port 443.

1. In the Tailscale Admin Console, go to **Access Control**.
2. Edit the JSON policy file to include a rule allowing your users (or a specific group) to access your tagged device on TCP port 443. tailscale.com

Example rule to add to your `acls` section:

```json
{
  "action": "accept",
  "src": ["group:your-users"],
  "dst": ["tag:your-tag-name:443"]
}
```

*This rule allows devices in `group:your-users` to connect to any device tagged with `tag:your-tag-name` specifically over TCP port 443. tailscale.com*

3. Click **Save** to apply the new policy.

Chatbot App is AI and can make mistakes. Check important information.

Add Anything

Drop your files here