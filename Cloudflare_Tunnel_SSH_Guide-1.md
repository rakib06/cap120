# Cloudflare Tunnel + SSH Setup Guide (Ubuntu Server)

## Overview

This guide shows how to securely access your Ubuntu Server over SSH
using **Cloudflare Tunnel** without opening port **22** on your router.

### Architecture

``` text
Your Laptop
      │
      ▼
Cloudflare Edge
      │
Cloudflare Tunnel (cloudflared)
      │
Ubuntu Server (SSH Port 22)
```

## Prerequisites

-   Ubuntu Server 24.04 LTS
-   A domain added to Cloudflare
-   Cloudflare Zero Trust account
-   SSH server installed

------------------------------------------------------------------------

# Step 1: Install OpenSSH Server

``` bash
sudo apt update
sudo apt install openssh-server -y
sudo systemctl enable ssh
sudo systemctl start ssh
sudo systemctl status ssh
```

Verify:

``` bash
ss -tlnp | grep :22
```

------------------------------------------------------------------------

# Step 2: Install cloudflared

``` bash
curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg | \
sudo gpg --dearmor -o /usr/share/keyrings/cloudflare-main.gpg

echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" | \
sudo tee /etc/apt/sources.list.d/cloudflared.list

sudo apt update
sudo apt install cloudflared -y
```

Check:

``` bash
cloudflared --version
```

------------------------------------------------------------------------

# Step 3: Authenticate

``` bash
cloudflared tunnel login
```

Authorize your domain in the browser.

------------------------------------------------------------------------

# Step 4: Create Tunnel

``` bash
cloudflared tunnel create ubuntu-server
```

Save the Tunnel ID.

------------------------------------------------------------------------

# Step 5: Create Configuration

Create:

``` text
/etc/cloudflared/config.yml
```

Contents:

``` yaml
tunnel: YOUR_TUNNEL_ID
credentials-file: /root/.cloudflared/YOUR_TUNNEL_ID.json

ingress:
  - hostname: ssh.example.com
    service: ssh://localhost:22
  - service: http_status:404
```

Replace:

-   `YOUR_TUNNEL_ID`
-   `ssh.example.com`

------------------------------------------------------------------------

# Step 6: Create DNS Record

``` bash
cloudflared tunnel route dns ubuntu-server ssh.example.com
```

------------------------------------------------------------------------

# Step 7: Install as a Service

``` bash
sudo cloudflared service install
sudo systemctl enable cloudflared
sudo systemctl start cloudflared
sudo systemctl status cloudflared
```

------------------------------------------------------------------------

# Step 8: Configure Cloudflare Access

1.  Go to Zero Trust Dashboard.
2.  Access → Applications.
3.  Add a Self-hosted application.
4.  Domain: `ssh.example.com`
5.  Allow your email or identity provider.
6.  Save.

------------------------------------------------------------------------

# Step 9: Install Cloudflare Client

Install **Cloudflare WARP** on the client PC and log in.

------------------------------------------------------------------------

# Step 10: Connect

``` bash
cloudflared access ssh --hostname ssh.example.com
```

Or configure SSH:

``` text
~/.ssh/config
```

``` text
Host myserver
    HostName ssh.example.com
    User ubuntu
    ProxyCommand cloudflared access ssh --hostname %h
```

Now connect:

``` bash
ssh myserver
```

------------------------------------------------------------------------

# Troubleshooting

Check services:

``` bash
systemctl status ssh
systemctl status cloudflared
```

View logs:

``` bash
journalctl -u cloudflared -f
```

Test local SSH:

``` bash
ssh localhost
```

------------------------------------------------------------------------

# Security Tips

-   Disable password authentication.
-   Use SSH keys.
-   Keep Ubuntu updated.
-   Protect SSH with Cloudflare Access.
-   Do **not** expose port 22 publicly.

------------------------------------------------------------------------

# Result

You can securely access your Ubuntu Server from anywhere without router
port forwarding or a public IP.
