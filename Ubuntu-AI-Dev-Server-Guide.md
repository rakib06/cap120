# Ubuntu 24.04 LTS as an AI Development Server — Complete Build Guide

**Target hardware:** ASUS laptop · 24 GB RAM · NVIDIA RTX 3050 Laptop (4 GB VRAM) · 512 GB NVMe SSD · Windows 11 pre-installed (dual boot).

**Role:** When Windows is booted it's a normal laptop. When Ubuntu is booted it behaves like a production dev server — headless-capable, SSH-first, GPU-ready for local LLMs, reachable on the LAN and (later) securely from anywhere.

> **How to read this.** Every step says *what* to do and *why*, with trade-offs. Commands assume username `rakibul` and hostname `ai-server` — replace with your own. Run nothing blindly; read the "why" first. Where a version number would go stale, the command is written to be version-agnostic (e.g. `ubuntu-drivers`), and I flag where to check the current release.

---

## A brutal-honesty note on your GPU before you start

The RTX 3050 Laptop has **4 GB of VRAM**. That is the single most important constraint in this whole build, so plan around it:

- **Fits comfortably on GPU (fast):** ~3B-class models at 4-bit — Llama 3.2 3B, Qwen2.5 3B, Phi-3-mini, Gemma 2 2B. These stay resident in VRAM and are snappy.
- **Works but partially offloads to CPU/RAM (slower):** 7–8B models at Q4 (Llama 3.1 8B, Qwen2.5 7B, Mistral 7B). Ollama will keep some layers on GPU and push the rest to your 24 GB of system RAM. Usable for chat, not for high throughput. Long context windows eat VRAM fast and make this worse.
- **Mostly CPU (slow):** 13B+ anything.
- **vLLM / large-batch serving:** effectively out of scope on 4 GB — it's built for bigger cards. Use **Ollama / llama.cpp** locally and burst to **AWS** (or a rented GPU) for anything heavy.

Your 24 GB of RAM is your real asset here — it lets CPU-offloaded models and big datasets breathe. Treat the GPU as an accelerator for small models and for CUDA/Hashcat experiments, not as a serving cluster.

---

## Table of Contents

1. [Disk Partitioning](#1-disk-partitioning)
2. [BIOS Configuration](#2-bios-configuration)
3. [Ubuntu Installation](#3-ubuntu-installation)
4. [Post-Installation](#4-post-installation)
5. [Security Hardening](#5-security-hardening)
6. [Networking](#6-networking)
7. [Docker Environment](#7-docker-environment)
8. [AI Environment](#8-ai-environment)
9. [Development Environment](#9-development-environment)
10. [Database Stack](#10-database-stack)
11. [Monitoring](#11-monitoring)
12. [Remote Access](#12-remote-access)
13. [Performance Optimization](#13-performance-optimization)
14. [Backup Strategy](#14-backup-strategy)
15. [Cybersecurity Toolkit](#15-cybersecurity-toolkit)
16. [AI Development Toolkit](#16-ai-development-toolkit)
17. [Final Folder Structure](#17-final-folder-structure)
18. [Automation Scripts](#18-automation-scripts)
19. [Production Checklist](#19-production-checklist)

---

## 0. Pre-flight (do this in Windows first)

Dual-boot corruption almost always traces back to skipping these. Do them **before** touching partitions or BIOS.

1. **Back up anything irreplaceable.** Repartitioning is low-risk but not zero-risk.
2. **Update Windows 11 fully**, then let it settle. A pending update mid-resize is asking for trouble.
3. **Disable Windows "Fast Startup".** Control Panel → Power Options → *Choose what the power buttons do* → *Change settings currently unavailable* → uncheck **Turn on fast startup**.
   - *Why:* Fast Startup is a hybrid hibernation. It leaves the NTFS filesystem in a "dirty" locked state. If Linux mounts it, or if you resize it while it thinks it's hibernated, you can corrupt the shared disk. This is the #1 dual-boot footgun.
4. **Disable hibernation** (optional but recommended): `powercfg /h off` in an admin PowerShell.
5. **Check / handle BitLocker.** `manage-bde -status`. If the OS drive shows *Protection On*, either **suspend** it before changing BIOS/Secure Boot, or have your **recovery key** saved. Changing Secure Boot or boot config can trigger a BitLocker recovery prompt on next Windows boot.
   - *Why:* BitLocker seals its key to the TPM + boot state. Alter the boot state without suspending and Windows demands the 48-digit key.
6. **Shrink the Windows partition from inside Windows**, not from the Linux installer.
   - `diskmgmt.msc` → right-click C: → **Shrink Volume** → shrink by the amount you want to give Ubuntu.
   - *Why:* Windows' own tool understands NTFS metadata, the MFT, and unmovable files. Shrinking NTFS from GParted works but is riskier. Do the shrink here; do the *creation* of Linux partitions in the Ubuntu installer.
   - Windows may only let you shrink partway because of unmovable files (page file, hibernation file, system restore). If it won't shrink enough: temporarily disable the page file, disable System Restore, disable hibernation (`powercfg /h off`), reboot, shrink, then re-enable what you want.

**How much to give each OS (512 GB ≈ 476 GiB usable):**

| OS | Recommended | Why |
|---|---|---|
| Windows 11 | keep ~110–130 GB | Enough for the OS, drivers, a few tools, one game/IDE. If you rarely use Windows, lean to 100 GB. |
| Ubuntu | the rest (~340–360 GB) | This is your working machine. Models, Docker images, and datasets consume space *fast*. |

Check your current Windows free space first — you can only shrink into what's actually free.

---

## 1. Disk Partitioning

You're on **UEFI + GPT** (Windows 11 requires it). Windows already created these partitions — **leave them alone**:

- **EFI System Partition (ESP)** — ~100–300 MB, FAT32. Holds bootloaders. **Ubuntu's GRUB installs into this same ESP** alongside the Windows Boot Manager. Do not format it.
- **Microsoft Reserved (MSR)** — 16 MB, no filesystem. Windows bookkeeping.
- **Windows (C:)** — your (now shrunk) NTFS partition.
- **Recovery** — one or more small NTFS partitions. Leave them.

### Recommended Ubuntu layout

In the freed space, create **one big root partition plus a swapfile** (swapfile, not a swap partition):

| Partition | Size | Type | Mount | Why |
|---|---|---|---|---|
| *(existing ESP)* | — | FAT32 | `/boot/efi` | Shared with Windows. Installer auto-detects it. |
| **root** | ~340–360 GB (all free space) | **ext4** | `/` | Everything: OS, packages, Docker, your `~` with models/datasets/projects. |
| **swap** | 16 GB **swapfile** (a file, created post-install) | — | — | Overflow + light paging. Not a partition. |

**Why one big root instead of separate `/` and `/home`?**

On a *space-constrained* 512 GB disk with a *variable* workload (some months you're heavy on Docker images, some on models, some on datasets), a fixed `/home` boundary is a liability: one side fills up while the other has room to spare. A single root pools all free space and never hits that wall. You get reinstall-safety and rollback from **Timeshift** (system snapshots) + **Restic** (data backups), covered in §14 — which is more robust than a separate `/home` anyway.

**Alternative — separate `/home` (choose this if you reinstall the OS often):**

| Partition | Size | Mount |
|---|---|---|
| root | ~100 GB ext4 | `/` |
| home | ~240 GB ext4 | `/home` |
| swapfile | 16 GB | — |

Trade-off: survives an OS reinstall without touching your data, at the cost of flexibility. For your situation I recommend the **single-root** layout; pick this only if wiping-and-reinstalling is a regular habit for you.

**Why a swapfile, not a swap partition?**
- Resizable anytime (`fallocate`), no repartitioning.
- Modern Ubuntu defaults to a swapfile; ext4 supports swapfiles fine.
- Size logic: with 24 GB RAM you rarely swap. 16 GB is generous headroom for memory spikes (big builds, large model loads, many containers). **Hibernation** would require swap ≥ RAM (24 GB+) *and* extra config, and hibernation is flaky on NVIDIA + dual-boot — so we **skip hibernation** and keep swap modest. We also add **ZRAM** (compressed RAM swap) in §13, which is faster than disk swap and reduces SSD writes.

**Why ext4 and not btrfs?**
ext4 is the boring, bulletproof default: predictable performance, universally understood recovery tools, zero surprises under Docker's overlay2 and heavy small-file I/O. **btrfs** gives native copy-on-write snapshots (nice with Timeshift's btrfs mode) but adds complexity and some write-amplification edge cases. For a workhorse dev server, choose **ext4 + Timeshift (rsync mode)**. Pick btrfs only if you specifically want instant CoW snapshots and know its quirks.

> You'll create the actual Linux partitions during the installer's **Manual** step (§3), and the **swapfile** after first boot (§4).

---

## 2. BIOS Configuration

Enter ASUS UEFI: power on and tap **F2** (or **Del**) repeatedly. Boot menu is **Esc** or **F8**. Some consumer ASUS laptops hide advanced settings — press **F7** or **Advanced Mode** if you only see EZ Mode.

> ⚠️ If BitLocker protection is **On**, **suspend it** (or have the recovery key) before changing Secure Boot or boot settings.

| Setting | Set to | Why |
|---|---|---|
| **UEFI / CSM** | **UEFI only** (CSM/Legacy **off**) | Windows 11 and modern Ubuntu are UEFI/GPT. Legacy/CSM would break the existing install and GPT boot. |
| **Secure Boot** | **Enabled** (recommended) | Ubuntu 24.04 fully supports Secure Boot. The NVIDIA driver's kernel module gets signed and enrolled via **MOK** during install (you set a one-time password and confirm on the blue MOK screen after first reboot). Keeping it on is the security-correct choice and it's no longer painful. **Escape hatch:** if you hit a driver-signing wall you can't resolve, disable Secure Boot — but try MOK first. |
| **TPM (PTT / fTPM)** | **Enabled** | Windows 11 requires it. Ubuntu doesn't need it but it's harmless. Disabling it breaks Windows/BitLocker. |
| **Fast Boot (BIOS)** | **Disabled** | This BIOS "Fast Boot" skips device init to shave seconds; disabling makes it reliable to enter the boot menu and detect the USB installer. *(Different thing from Windows "Fast Startup," which you already disabled — that one is mandatory-off.)* |
| **Boot Order** | Set **USB first** for install; afterward **ubuntu (GRUB)** first | After install, GRUB is your boot menu and chainloads Windows. If the firmware keeps booting straight to Windows, put `ubuntu` above `Windows Boot Manager`, or use the Esc/F8 one-time boot menu. |
| **Virtualization — Intel VT-x / AMD SVM** | **Enabled** | Required for Docker's Linux VMs, KVM, VMware, VirtualBox, nested containers. |
| **VT-d / AMD IOMMU** | **Enabled** | Needed for device passthrough (GPU/PCI passthrough to VMs) and better isolation. Enable now so it's there when you learn K8s/VMs. |
| **RAM XMP / DOCP** | Optional | Enables rated RAM speed. Fine to enable if stable; not essential. |

**Save & Exit** (F10). Insert the Ubuntu USB, reboot, and boot from it (Esc/F8 menu → your USB).

**Preparing the USB (from Windows):** download the Ubuntu 24.04 LTS Desktop ISO from ubuntu.com, then write it with **Rufus** (GPT / UEFI target) or **balenaEtcher**. **Ventoy** is great if you want a multi-ISO stick (drop the ISO onto a Ventoy USB, no re-flashing).

---

## 3. Ubuntu Installation

Ubuntu 24.04 uses the newer Flutter-based installer. Screen by screen:

1. **GRUB boot menu of the USB** → choose **Try or Install Ubuntu**.
2. **Language** → English (or your choice). Affects installer + default system locale.
3. **Accessibility / Keyboard layout** → English (US) unless yours differs. *Test the layout box.*
4. **Connect to the internet** → join your **Wi-Fi** now.
   - *Why:* lets the installer fetch updates and the proprietary GPU driver + codecs during install, saving a round-trip.
5. **Try or Install** → **Install Ubuntu**.
6. **Type of installation** → **Interactive installation** (you make the choices) rather than Automated.
7. **Applications selection** → **Default selection** is enough (browser + core utilities). **Extended selection** preinstalls office/utility apps — pick it only if you want them; on a dev server, Default keeps it lean.
8. **Proprietary software** → **check** *"Install third-party software for graphics and Wi-Fi hardware and additional media formats."*
   - *Why:* pulls the NVIDIA proprietary driver path and restricted media codecs. With Secure Boot on, this triggers **MOK enrollment** (you'll set a password now, confirm after reboot). Saves you doing it manually later.
9. **Disk setup — the critical screen.** Options shown:
   - *Install Ubuntu alongside Windows Boot Manager* — automatic, uses a slider. Easy but gives you less control over sizes.
   - *Erase disk and install Ubuntu* — **DO NOT** choose this. It wipes Windows.
   - **Manual installation** (a.k.a. "Something else") — **choose this** for full control.
10. **Manual partitioning:**
    - You'll see your disk (e.g. `/dev/nvme0n1`) with the existing Windows/EFI/recovery partitions and your **free space**.
    - **Do not touch** the ESP, MSR, Windows, or Recovery partitions.
    - Select the **free space** → **+** to create:
      - **Root:** Size = all remaining free space (or ~100 GB if doing the separate-`/home` layout). Type = **Ext4**. Mount point = **`/`**.
      - *(Separate-home layout only)* another Ext4 partition mounted at **`/home`**.
      - **No swap partition** — we use a swapfile after boot.
    - **"Device for boot loader installation"** → select the **whole disk** (`/dev/nvme0n1`), **not** a partition.
      - *Why:* GRUB writes to the existing ESP and registers with UEFI. Pointing it at a partition instead of the disk is a classic mistake that breaks the boot entry.
    - Review carefully → **Install Now** → confirm the write.
11. **Where are you? (timezone)** → e.g. *Asia/Dhaka*. Sets clock + `timedatectl`.
    - *Dual-boot clock tip:* Linux uses UTC for the hardware clock, Windows uses local time, so one OS can show the wrong time. Fix later with `timedatectl set-local-rtc 0` on Linux **and** set Windows to UTC via registry, **or** just let Linux own UTC and correct Windows. (Covered as a note; not urgent.)
12. **Create your account:**
    - **Your name**, **computer's name** = your **hostname** (e.g. `ai-server`), **username** (e.g. `rakibul`), **strong password**.
    - **Do NOT enable auto-login.** A server logs in with a password/keys, never automatically.
13. **Install** → wait → **Restart now** → remove the USB when prompted.
14. **MOK enrollment (if Secure Boot + NVIDIA):** on first reboot a blue **MOK Manager** screen appears → **Enroll MOK** → **Continue** → enter the password you set at step 8 → reboot. Skip this and the NVIDIA module won't load under Secure Boot.
15. **GRUB menu** now shows **Ubuntu** and **Windows Boot Manager**. Boot into Ubuntu.

---

## 4. Post-Installation

First boot into Ubuntu. Everything below is in a terminal. Run as your user with `sudo` where shown.

### 4.1 Update the system
```bash
sudo apt update && sudo apt full-upgrade -y
sudo apt install -y build-essential curl wget git vim ca-certificates gnupg lsb-release software-properties-common apt-transport-https
sudo reboot   # if the kernel was updated
```
*Why:* `full-upgrade` resolves dependency changes (safe on a fresh install). `build-essential` + toolchain are prerequisites for almost everything that follows.

### 4.2 CPU microcode + firmware
```bash
# Intel CPUs:
sudo apt install -y intel-microcode
# AMD CPUs:
sudo apt install -y amd64-microcode
# Both are safe to install; only the matching one activates. Find your CPU:
lscpu | grep -E 'Model name|Vendor'
```
*Why:* microcode ships CPU errata/security fixes (Spectre-class mitigations, stability). `lscpu` is how you "auto-detect and optimize" — ASUS RTX 3050 laptops are typically Intel 11th/12th-gen or AMD Ryzen; the governor/thermal choices in §13 adapt to which you have.

### 4.3 NVIDIA driver
```bash
ubuntu-drivers devices                 # see recommended driver
sudo ubuntu-drivers install            # install the recommended (signed) driver
# If you prefer to pin a version instead:
#   sudo apt install nvidia-driver-550   (check the recommended number first)
sudo reboot
# Verify after reboot:
nvidia-smi
```
*Why:* `ubuntu-drivers` picks the correct, Secure-Boot-signed proprietary driver for your card and kernel, so you don't fight module signing. `nvidia-smi` should list the RTX 3050 and a driver + CUDA *runtime* version. If it errors under Secure Boot, re-check MOK enrollment (§3.14).

### 4.4 CUDA — install *only if you actually need it*
**You almost certainly do NOT need the full CUDA Toolkit.** Read this before installing anything:

- **Ollama** ships its own CUDA runtime — needs only the driver. ✅ nothing to do.
- **PyTorch / TensorFlow** installed via pip **bundle their own CUDA runtime** in the wheels — needs only the driver. ✅ nothing to do.
- **GPU inside Docker** needs the **NVIDIA Container Toolkit** (§7), *not* the CUDA toolkit on the host.
- You only need the **CUDA Toolkit** (`nvcc`, headers) if you **compile CUDA/C++ code yourself** (custom kernels, building llama.cpp from source with CUDA, some research code).

If you genuinely need it, install via NVIDIA's CUDA apt repo (pick the current version from developer.nvidia.com/cuda-downloads) rather than the older distro `nvidia-cuda-toolkit` package, to get a recent `nvcc`. Otherwise **skip it** and save several GB and a lot of version-mismatch pain.

### 4.5 Media codecs
```bash
sudo apt install -y ubuntu-restricted-extras
```
*Why:* MP3/H.264/fonts etc. (If you ticked the codecs box in the installer, some are already present; this fills gaps.)

### 4.6 Swapfile (16 GB)
```bash
sudo swapoff -a 2>/dev/null || true                 # if any tiny default swap exists
sudo fallocate -l 16G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
free -h                                              # confirm 16 Gi swap
```
*Why:* file-based swap you can resize anytime. `chmod 600` keeps it root-only. Swappiness tuning is in §13.

### 4.7 Power management (laptop-as-server)
```bash
# 24.04 ships power-profiles-daemon by default. Use it OR TLP — never both.
powerprofilesctl set performance      # when doing heavy AI/build work on AC
# powerprofilesctl set balanced       # normal
```
*Why:* On AC as a "server," `performance` keeps the CPU from downclocking mid-workload — at the cost of more heat/fan/power (relevant given load-shedding; on battery, use `balanced`). **Do not install TLP alongside power-profiles-daemon** — they conflict. Use **TLP** *instead* only if you want fine-grained battery/thermal control (`sudo apt install tlp`, then remove/disable power-profiles-daemon first). See §13 for governor details.

### 4.8 TRIM (SSD)
```bash
sudo systemctl enable --now fstrim.timer
systemctl status fstrim.timer         # weekly by default
```
*Why:* periodic `fstrim` tells the SSD which blocks are free, sustaining write performance and endurance. Weekly (the default) is better than continuous `discard` for most NVMe drives.

### 4.9 Firewall (baseline — full config in §5)
```bash
sudo apt install -y ufw
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow OpenSSH
sudo ufw enable
sudo ufw status verbose
```
*Why:* deny-by-default inbound is the foundation. We open only what we need. (SSH is opened before enabling to avoid any lockout habit — harmless on a local machine, essential muscle memory for remote ones.)

Reboot once more, then move on to hardening.

---

## 5. Security Hardening

This is a "production server," so treat it like one even on the LAN.

### 5.1 SSH keys (do this first, from your client machine)
On **Windows** (PowerShell) or any other client — **not** on the server:
```bash
ssh-keygen -t ed25519 -C "rakibul@windows-laptop"
# Accept default path, set a passphrase.
```
*Why ed25519:* modern, short, fast, and stronger than legacy RSA-2048. The passphrase protects the key at rest.

Copy the **public** key to the server:
```bash
# Linux/macOS client:
ssh-copy-id rakibul@ai-server.local
# Windows client (no ssh-copy-id):
type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh rakibul@ai-server.local "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
```
Test: `ssh rakibul@ai-server.local` should log in **using the key** (it'll ask for the key passphrase, not your Linux password).

### 5.2 Harden `sshd` with a drop-in
24.04's `sshd_config` includes `/etc/ssh/sshd_config.d/*.conf`, so add a clean override instead of editing the main file:
```bash
sudo tee /etc/ssh/sshd_config.d/99-hardening.conf > /dev/null << 'CONF'
# --- Auth ---
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
KbdInteractiveAuthentication no
AuthenticationMethods publickey
MaxAuthTries 3
LoginGraceTime 20
# --- Scope ---
AllowUsers rakibul
# Port 22            # optionally change to e.g. 2222 (see note)
# --- Hygiene ---
X11Forwarding no
AllowAgentForwarding no
ClientAliveInterval 300
ClientAliveCountMax 2
CONF

# VALIDATE before restarting — a syntax error can lock you out on remote boxes:
sudo sshd -t && sudo systemctl restart ssh
```
**Only set `PasswordAuthentication no` after you've confirmed key login works.** Otherwise you can lock yourself out (on this local machine you can always fix it at the keyboard, but build the safe habit).

- `PermitRootLogin no` — never SSH in as root; use your user + `sudo`.
- `AllowUsers rakibul` — allow-list; nobody else can even attempt auth.
- **Changing the port** (e.g. 2222) mainly cuts log noise from bots — it's *not* real security (a port scan finds it in seconds). Keys + Fail2Ban do the actual work. If you change it, update UFW: `sudo ufw allow 2222/tcp` and `sudo ufw delete allow OpenSSH`.

### 5.3 Fail2Ban
```bash
sudo apt install -y fail2ban
sudo tee /etc/fail2ban/jail.local > /dev/null << 'CONF'
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5
backend  = systemd

[sshd]
enabled = true
CONF
sudo systemctl enable --now fail2ban
sudo fail2ban-client status sshd
```
*Why:* bans IPs that hammer SSH. With key-only auth it's less critical, but it's cheap insurance the moment any port is reachable beyond the LAN. `backend = systemd` reads the journal (correct for 24.04).

### 5.4 Automatic security updates
```bash
sudo apt install -y unattended-upgrades apt-listchanges
sudo dpkg-reconfigure -plow unattended-upgrades      # choose "Yes"
```
Tune `/etc/apt/apt.conf.d/50unattended-upgrades`:
```bash
# Auto-remove unused deps; optionally auto-reboot at a quiet hour.
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Automatic-Reboot "false";        # true only if you're OK with surprise reboots
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
```
*Why:* unattended **security** patches close the window between disclosure and exploitation. Keep auto-reboot **off** on a machine you SSH into mid-task (or schedule it for a dead hour); a kernel update reboot mid-training run is annoying.

### 5.5 Audit logging (auditd)
```bash
sudo apt install -y auditd audispd-plugins
sudo systemctl enable --now auditd
# A few high-signal rules:
sudo tee /etc/audit/rules.d/hardening.rules > /dev/null << 'CONF'
-w /etc/passwd -p wa -k identity
-w /etc/shadow -p wa -k identity
-w /etc/sudoers -p wa -k priv
-w /etc/ssh/sshd_config -p wa -k sshd
-w /var/log/auth.log -p wa -k authlog
-a always,exit -F arch=b64 -S execve -F euid=0 -k rootcmd
CONF
sudo augenrules --load && sudo systemctl restart auditd
sudo ausearch -k identity --start today | head   # query example
```
*Why:* as a security student you'll want the forensic trail — who changed `sudoers`, edits to shadow/ssh config, root command execution. `auditd` is heavier than needed for a pure personal box, but it's the right tool and pairs with your OSQuery capstone work. Trim rules if the logs get noisy.

### 5.6 Baseline best practices (checklist form)
- **Least privilege:** one sudo user (you); no shared accounts; `sudo` per-command, not a root shell.
- **No secrets in the repo/shell history:** use `.env` files (git-ignored), a `pass`/`age`/`sops` vault, or Docker secrets. `export HISTCONTROL=ignorespace` to keep prefixed-with-space commands out of history.
- **Keep Secure Boot on**, firewall on, only expose what you use.
- **Patch weekly** (script in §18) even with unattended-upgrades on.
- **rootkit spot-checks** (occasional, not a cron): `sudo apt install rkhunter chkrootkit` then run manually.
- **Expose nothing to the internet directly** — use Tailscale/Cloudflare Tunnel (§12), never a port-forward to SSH.
- **Ethics/legal:** the offensive tools in §15 are for systems you own or are explicitly authorized to test. Full stop.

---

## 6. Networking

You're on Wi-Fi and Ubuntu **Desktop**, so **NetworkManager** manages the connection (not `systemd-networkd`). That changes how you set a static IP.

### 6.1 Hostname
```bash
sudo hostnamectl set-hostname ai-server
# Optional friendly name:
sudo hostnamectl set-hostname "AI Dev Server" --pretty
hostnamectl
```

### 6.2 Static IP — prefer a **DHCP reservation**, fall back to a NetworkManager static
A laptop moves between networks. A hard static IP that's valid at home breaks on other Wi-Fi. So:

- **Best for a laptop:** set a **DHCP reservation** on your router (bind the laptop's Wi-Fi MAC to a fixed IP like `192.168.0.50`). The laptop stays on DHCP and "just works" everywhere, but always gets the same IP at home. No client config, no breakage elsewhere.
- **If you want a device-side static** (home network only), do it per-connection in NetworkManager so it doesn't follow you:
```bash
nmcli connection show                       # find your Wi-Fi connection name
nmcli connection modify "YOUR_WIFI" \
  ipv4.method manual \
  ipv4.addresses 192.168.0.50/24 \
  ipv4.gateway 192.168.0.1 \
  ipv4.dns "1.1.1.1,8.8.8.8"
nmcli connection up "YOUR_WIFI"
ip -4 addr show                             # verify
```
*Why NetworkManager/`nmcli` and not Netplan directly:* on Desktop, Netplan's renderer **is** NetworkManager, so editing `/etc/netplan/*.yaml` for Wi-Fi is awkward and can clash with the GUI. `nmcli` is the native, reliable path here. (On Ubuntu **Server**, you'd use `systemd-networkd` via Netplan instead.)

### 6.3 DNS
`systemd-resolved` handles DNS. Check/point it:
```bash
resolvectl status                           # see active DNS servers
# Setting DNS via nmcli (above) is the clean per-connection way.
```
*Why 1.1.1.1 / 8.8.8.8:* fast, reliable public resolvers. Swap for your preferred (e.g. a local Pi-hole) later.

### 6.4 mDNS (`.local` discovery)
```bash
sudo apt install -y avahi-daemon libnss-mdns
sudo systemctl enable --now avahi-daemon
# Now reachable as ai-server.local from other devices
ping ai-server.local
```
*Why:* zero-config LAN name resolution. From **Windows 10/11** `.local` resolves natively; from Linux/macOS too. Means you SSH to `ai-server.local` instead of memorizing an IP.

### 6.5 SSH reachability on the LAN
Already installed (`openssh-server` ships with Desktop or `sudo apt install openssh-server`). With UFW allowing OpenSSH (§4.9/§5), from any LAN device:
```bash
ssh rakibul@ai-server.local
```

### 6.6 Remote access (outside home) — pointer
Covered fully in §12. **Do not** port-forward SSH on your router — use **Tailscale** (mesh VPN, works even behind your ISP's CGNAT, which is common in Bangladesh) for admin/SSH and **Cloudflare Tunnel** for any public web service.

### 6.7 Network troubleshooting toolkit
```bash
ip a                      # interfaces + addresses
ip route                  # routing table / default gateway
resolvectl status         # DNS state
ss -tulpn                 # listening ports + owning process (replaces netstat)
nmcli device status       # connection state
ping -c4 1.1.1.1          # raw connectivity (no DNS)
ping -c4 google.com       # DNS + connectivity
traceroute google.com     # path (apt install traceroute)
mtr google.com            # live traceroute+ping (apt install mtr-tiny)
sudo tcpdump -i any port 22   # watch SSH traffic live
```
Mental order when something's broken: **link up? → IP assigned? → gateway reachable? → DNS resolving? → service listening (`ss -tulpn`)? → firewall allowing (`ufw status`)?**

---

## 7. Docker Environment

Install Docker from the **official Docker repo**, not the distro `docker.io` package (which lags).

### 7.1 Install Docker Engine + Compose plugin
```bash
# Official repo:
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo $VERSION_CODENAME) stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```
*Note:* `docker compose` (v2, a plugin subcommand) is what you install — not the old `docker-compose` binary.

### 7.2 Run Docker as your user
```bash
sudo usermod -aG docker $USER
newgrp docker            # or log out/in
docker run --rm hello-world
```
⚠️ **Security reality:** the `docker` group is **root-equivalent** — a member can mount the host filesystem and become root. That's the accepted trade-off for convenience on a single-admin dev box (it's you). If you want real isolation, use **rootless Docker** (next).

### 7.3 Rootless Docker — when and why
```bash
# Optional: run the daemon as your unprivileged user
sudo apt install -y uidmap dbus-user-session
dockerd-rootless-setuptool.sh install
systemctl --user enable --now docker
```
- **Pro:** a container escape lands as your user, not root — much better blast radius.
- **Con:** **GPU passthrough is fiddly** in rootless mode, some networking features are limited, and ports <1024 need extra config. For your **GPU-heavy AI workloads**, rootless adds friction.
- **Recommendation:** use **rootful** Docker (you're the only admin) *and* be aware of the docker-group risk. Reach for **rootless** for untrusted/experimental containers or if you later multi-user this box.

### 7.4 Storage, logging, address pools — `daemon.json`
```bash
sudo tee /etc/docker/daemon.json > /dev/null << 'CONF'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "storage-driver": "overlay2",
  "default-address-pools": [
    { "base": "172.30.0.0/16", "size": 24 }
  ]
}
CONF
sudo systemctl restart docker
```
- **Log rotation is the important one:** without `max-size`/`max-file`, container logs grow unbounded and can fill your disk. This caps them.
- `overlay2` is the correct modern storage driver on ext4.
- **`default-address-pools`** avoids Docker's default `172.17/172.18` subnets colliding with your LAN/VPN ranges — a subtle source of "container can't reach the internet" bugs. Adjust if `172.30/16` clashes with anything you use.
- **Data location:** Docker stores images/volumes under `/var/lib/docker` (on your big root — fine). If you'd used the separate-`/home` layout and root were small, you'd add `"data-root": "/home/docker-data"` here.

### 7.5 GPU support in Docker (NVIDIA Container Toolkit)
```bash
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | \
  sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | \
  sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
sudo apt update && sudo apt install -y nvidia-container-toolkit
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
# Test GPU visibility inside a container:
docker run --rm --gpus all nvidia/cuda:12.4.1-base-ubuntu22.04 nvidia-smi
```
*Why:* this is what lets `--gpus all` expose your RTX 3050 to containers — the host only needs the **driver** (not the CUDA toolkit). This is the piece that makes GPU-accelerated Docker (Ollama-in-Docker, PyTorch containers) work.

### 7.6 Volumes & networking hygiene
- Prefer **named volumes** (`docker volume create`) for stateful data (DB files) over bind mounts — they're managed, portable, and backup-friendly. Use **bind mounts** for code you're actively editing.
- Create a **user-defined bridge network** per project so containers resolve each other by name: `docker network create appnet`.
- Never publish DB/admin ports to `0.0.0.0` on an internet-reachable host; bind to `127.0.0.1` or reach them over Tailscale.

### 7.7 Docker security best practices
- Pin image tags (avoid bare `:latest` in anything you care about); prefer official/verified images.
- **Scan images:** `docker scout quickview` / `docker scout cves <image>`.
- Run containers as non-root inside (`USER` in Dockerfile) where possible.
- Keep the socket local — **never** expose `tcp://` Docker API without mTLS; use SSH-based remote contexts instead (§12).
- Prune regularly (script in §18): `docker system prune -f`.

---

## 8. AI Environment

Philosophy: **keep the system Python clean.** Manage per-project environments with fast tooling; never `sudo pip install` into the OS Python.

### 8.1 Python + modern tooling
Ubuntu 24.04 ships **Python 3.12**. Add the isolation/env tools:
```bash
# pipx — installs Python CLI apps in isolated venvs, on your PATH
sudo apt install -y pipx
pipx ensurepath

# uv — extremely fast package/venv/Python-version manager (Astral). Your default.
curl -LsSf https://astral.sh/uv/install.sh | sh
# reopen shell, then:
uv --version
```
- **uv** is the recommendation for day-to-day: it creates venvs, resolves/install deps 10–100× faster than pip, and can even install Python versions (`uv python install 3.11`). Per project: `uv venv && source .venv/bin/activate && uv pip install -r requirements.txt` — or use `uv init`/`uv add` with `pyproject.toml`.
- **Poetry** (via pipx: `pipx install poetry`) — install only if a project already uses it. uv is faster and increasingly the default; don't adopt both without reason.
- **Conda?** Skip it unless a specific package (some GPU/scientific stacks, RAPIDS) demands conda. If you must, use **Miniforge** (conda-forge default, cleanly licensed) not full Anaconda — lighter and avoids Anaconda's commercial-use licensing questions.

### 8.2 Ollama (local LLM runtime)
```bash
curl -fsSL https://ollama.com/install.sh | sh
# It auto-detects the NVIDIA GPU. Verify:
ollama --version
# Pull GPU-friendly small models for 4 GB VRAM:
ollama run llama3.2:3b          # ~fits on GPU
ollama run qwen2.5:3b
ollama run phi3:mini
```
**4 GB VRAM tuning:**
- Prefer **3B models at Q4** for full-GPU speed. 7–8B Q4 will run but partially offload to CPU/RAM (slower).
- **Keep context modest** (`num_ctx`) — large contexts blow past 4 GB.
- Move the model store off root if you like (models are big) — see §8.5.
- **LAN access:** to reach Ollama's API from other devices, bind it to all interfaces via a systemd override:
```bash
sudo systemctl edit ollama
# add:
#   [Service]
#   Environment="OLLAMA_HOST=0.0.0.0"
sudo systemctl restart ollama
sudo ufw allow from 192.168.0.0/24 to any port 11434   # LAN only, never 0.0.0.0 to the internet
```
⚠️ Ollama's API is **unauthenticated** — expose it only to your LAN/Tailnet, never straight to the internet.

### 8.3 Open WebUI (ChatGPT-style front end for Ollama) — via Docker
```bash
# ~/docker/open-webui/docker-compose.yml
docker run -d --name open-webui --restart unless-stopped \
  -p 3000:8080 \
  -e OLLAMA_BASE_URL=http://host.docker.internal:11434 \
  --add-host=host.docker.internal:host-gateway \
  -v open-webui:/app/backend/data \
  ghcr.io/open-webui/open-webui:main
# Browse http://ai-server.local:3000 — first user you create becomes admin.
```
*Why Docker:* clean upgrades, isolated deps. The UI itself needs no GPU (Ollama does the compute). Set up its built-in auth; if you later expose it, front it with Cloudflare Tunnel + Access (§12), not a raw port.

### 8.4 NVIDIA Container Toolkit
Already installed in §7.5 — that's what gives containers (including a Dockerized Ollama, if you prefer that over the host install) GPU access.

### 8.5 Model & cache storage
Point big caches at a roomy, backed-up location under your home:
```bash
mkdir -p ~/models/ollama ~/models/hf
# In ~/.bashrc:
echo 'export HF_HOME="$HOME/models/hf"' >> ~/.bashrc          # HuggingFace cache
# Ollama model dir via systemd override (if you want it under ~/models):
#   Environment="OLLAMA_MODELS=/home/rakibul/models/ollama"
```
*Why:* HF and Ollama downloads are multi-GB each; centralizing them keeps them findable, backup-able, and off any small partition.

### 8.6 GPU monitoring
```bash
sudo apt install -y nvtop
nvtop                              # live GPU/VRAM/process view (like htop for the GPU)
watch -n1 nvidia-smi               # classic snapshot loop
nvidia-smi -pm 1                   # enable persistence mode (steadier, see §13)
```

---

## 9. Development Environment

### 9.1 VS Code
```bash
# Microsoft repo (auto-updates with apt):
sudo install -m 0755 -d /etc/apt/keyrings
wget -qO- https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor | sudo tee /etc/apt/keyrings/packages.microsoft.gpg > /dev/null
echo "deb [arch=amd64,arm64,armhf signed-by=/etc/apt/keyrings/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main" | sudo tee /etc/apt/sources.list.d/vscode.list > /dev/null
sudo apt update && sudo apt install -y code
```

### 9.2 Remote-SSH (the key workflow for a server)
The "server" pattern: run VS Code on your **Windows/other machine**, install the **Remote - SSH** extension, and connect *into* `ai-server` — your code, terminals, and extensions run on the server while the UI is local.
- On the client: install "Remote - SSH", then **Connect to Host** → `rakibul@ai-server.local` (over Tailscale when remote — §12).
- Add a `~/.ssh/config` entry on the client for one-click connect:
```
Host ai-server
    HostName ai-server.local
    User rakibul
    IdentityFile ~/.ssh/id_ed25519
```
*Why:* you edit on a laptop but compute/GPU/Docker all live on the server. This is the single most useful dev ergonomic in your setup.

### 9.3 Git + GitHub
```bash
sudo apt install -y git
git config --global user.name  "Md Rakibul Hasan Molla"
git config --global user.email "you@example.com"
git config --global init.defaultBranch main
git config --global pull.rebase true
# SSH key for GitHub (separate from your login key is fine):
ssh-keygen -t ed25519 -C "github-ai-server"
cat ~/.ssh/id_ed25519.pub        # add to GitHub → Settings → SSH keys

# GitHub CLI:
(type -p wget >/dev/null || sudo apt install wget -y)
sudo mkdir -p -m 755 /etc/apt/keyrings
wget -qO- https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null
sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list > /dev/null
sudo apt update && sudo apt install -y gh
gh auth login
```

### 9.4 Node.js + pnpm (version-flexible)
```bash
# fnm — fast Node version manager (better than a single apt version):
curl -fsSL https://fnm.vercel.app/install | bash
# reopen shell:
fnm install --lts && fnm default lts-latest
node -v
# pnpm via Corepack (ships with Node):
corepack enable && corepack prepare pnpm@latest --activate
pnpm -v
```
*Why fnm/nvm over apt:* projects pin different Node versions; a manager switches per-project. `pnpm` is faster and more disk-efficient than npm (content-addressed store).

### 9.5 Java (SDKMAN for multi-version)
```bash
curl -s "https://get.sdkman.io" | bash
source "$HOME/.sdkman/bin/sdkman-init.sh"
sdk install java 21.0.4-tem      # Temurin LTS; pick current with: sdk list java
sdk install gradle
sdk install maven
```
*Why SDKMAN:* clean multi-JDK + Gradle/Maven/Kotlin management without fighting apt alternatives.

### 9.6 Go
```bash
# Official tarball (newer than apt). Check current version at go.dev/dl:
GO_VER=1.23.4
wget https://go.dev/dl/go${GO_VER}.linux-amd64.tar.gz
sudo rm -rf /usr/local/go && sudo tar -C /usr/local -xzf go${GO_VER}.linux-amd64.tar.gz
echo 'export PATH=$PATH:/usr/local/go/bin:$HOME/go/bin' >> ~/.bashrc
source ~/.bashrc && go version
```

### 9.7 Rust (optional)
```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
source "$HOME/.cargo/env" && rustc --version
```
*Why rustup:* the canonical toolchain manager; needed if you build fast tooling or some ML/crypto crates.

### 9.8 Build tools & common libs
```bash
sudo apt install -y build-essential cmake pkg-config libssl-dev libffi-dev \
  python3-dev libpq-dev zlib1g-dev clang lld ninja-build
```
*Why:* headers/compilers that Python wheels, Rust crates, and native builds routinely need (e.g. `psycopg` needs `libpq-dev`, many crypto libs need `libssl-dev`).

---

## 10. Database Stack

**Recommendation: run databases in Docker Compose**, not as native apt services. Reasons: disposable, version-pinned per project, no polluting the host, trivial to reset, and matches your containerized workflow. (Native install is fine for a single always-on primary DB — noted at the end.)

### 10.1 Postgres + Redis + pgAdmin (one compose stack)
```yaml
# ~/docker/data-stack/docker-compose.yml
services:
  postgres:
    image: postgres:16
    container_name: postgres
    restart: unless-stopped
    environment:
      POSTGRES_USER: rakibul
      POSTGRES_PASSWORD: ${PG_PASSWORD}     # from .env, never inline
      POSTGRES_DB: devdb
    ports:
      - "127.0.0.1:5432:5432"               # localhost only; reach remotely via Tailscale
    volumes:
      - pgdata:/var/lib/postgresql/data
    shm_size: "256mb"

  redis:
    image: redis:7
    container_name: redis
    restart: unless-stopped
    command: ["redis-server", "--appendonly", "yes", "--requirepass", "${REDIS_PASSWORD}"]
    ports:
      - "127.0.0.1:6379:6379"
    volumes:
      - redisdata:/data

  pgadmin:
    image: dpage/pgadmin4
    container_name: pgadmin
    restart: unless-stopped
    environment:
      PGADMIN_DEFAULT_EMAIL: you@example.com
      PGADMIN_DEFAULT_PASSWORD: ${PGADMIN_PASSWORD}
    ports:
      - "127.0.0.1:5050:80"
    volumes:
      - pgadmindata:/var/lib/pgadmin

volumes:
  pgdata:
  redisdata:
  pgadmindata:
```
```bash
# ~/docker/data-stack/.env  (chmod 600, git-ignored)
PG_PASSWORD=change-me-strong
REDIS_PASSWORD=change-me-strong
PGADMIN_PASSWORD=change-me-strong
```
```bash
cd ~/docker/data-stack && docker compose up -d && docker compose ps
```
- **Binding to `127.0.0.1`** keeps these off the network; you reach them from other machines through the Tailscale interface or an SSH tunnel — never a raw internet port.
- **Redis with a password + AOF persistence** — an open, passwordless Redis is one of the most-exploited misconfigs on the internet.
- **pgAdmin** at `http://ai-server.local:5050` (through the tunnel/VPN when remote).

### 10.2 Backup strategy for DBs
```bash
# Logical dump (put in a cron/systemd timer, ship the file to Restic in §14):
docker exec postgres pg_dump -U rakibul -d devdb -Fc -f /tmp/devdb.dump
docker cp postgres:/tmp/devdb.dump ~/backups/db/devdb-$(date +%F).dump
# All DBs / roles:
docker exec postgres pg_dumpall -U rakibul > ~/backups/db/all-$(date +%F).sql
```
- Nightly `pg_dump -Fc` (custom format = compressed, selective restore) → then Restic picks up `~/backups/db`.
- For point-in-time recovery you'd add WAL archiving — overkill for dev; logical dumps are enough.
- **Redis:** the AOF/RDB files live in the `redisdata` volume; back the volume up (Restic on the volume's path or `redis-cli SAVE` then copy).

### 10.3 Performance tuning (Postgres, for 24 GB RAM)
Reasonable starting points (via a mounted `postgresql.conf` or `ALTER SYSTEM`):
```conf
shared_buffers = 4GB              # ~25% of RAM you allot to PG
effective_cache_size = 12GB       # ~50–75% of total RAM (a hint, not an allocation)
work_mem = 64MB                   # per-sort/hash; raise for analytics, careful with many connections
maintenance_work_mem = 1GB        # faster VACUUM / index builds
random_page_cost = 1.1            # SSD: near-sequential cost
effective_io_concurrency = 200    # NVMe can do lots of concurrent I/O
max_connections = 100
```
*Why:* Postgres ships conservative defaults for tiny machines. On 24 GB, giving it real `shared_buffers` and telling it the OS cache is large (`effective_cache_size`) plus SSD-aware costs (`random_page_cost`) massively improves planning and throughput. Since you may run models + DB + containers simultaneously, don't hand PG *all* the RAM — the ~4 GB/12 GB split leaves room.

### 10.4 Native install (alternative)
If you want an always-on system Postgres instead of Docker:
```bash
sudo apt install -y postgresql postgresql-contrib redis-server
sudo systemctl enable --now postgresql redis-server
```
Trade-off: simpler "always there," but version upgrades and resets are more manual, and it lives on the host. For your multi-project, container-native style, Docker wins.

---

## 11. Monitoring

Two layers: **quick CLI tools** for eyeballing, and a **Prometheus + Grafana** stack for dashboards/history.

### 11.1 CLI tools
```bash
sudo apt install -y htop btop iotop nvtop lm-sensors smartmontools sysstat
sudo sensors-detect --auto      # then: sensors  (CPU/board temps)
```
- **htop / btop** — processes, CPU, RAM (btop is the prettier, mouse-driven one).
- **nvtop** — GPU/VRAM/per-process GPU usage.
- **iotop** — which process is hammering the disk.
- **sensors** (lm-sensors) — CPU/motherboard temperatures.
- **smartctl** (smartmontools) — SSD health: `sudo smartctl -a /dev/nvme0n1` (watch *Percentage Used* / *Media Errors* / *Available Spare*).
- **sar** (sysstat) — historical CPU/mem/IO if you enable it.

### 11.2 Prometheus + Grafana + exporters (Docker)
```yaml
# ~/docker/monitoring/docker-compose.yml
services:
  prometheus:
    image: prom/prometheus
    restart: unless-stopped
    volumes:
      - ./prometheus.yml:/etc/prometheus/prometheus.yml:ro
      - promdata:/prometheus
    ports: ["127.0.0.1:9090:9090"]

  grafana:
    image: grafana/grafana
    restart: unless-stopped
    environment:
      GF_SECURITY_ADMIN_PASSWORD: ${GRAFANA_PASSWORD}
    volumes:
      - grafanadata:/var/lib/grafana
    ports: ["127.0.0.1:3001:3000"]

  node-exporter:
    image: prom/node-exporter
    restart: unless-stopped
    pid: host
    network_mode: host
    command:
      - '--path.rootfs=/host'
    volumes:
      - '/:/host:ro,rslave'

  cadvisor:
    image: gcr.io/cadvisor/cadvisor
    restart: unless-stopped
    privileged: true
    devices: ["/dev/kmsg"]
    volumes:
      - /:/rootfs:ro
      - /var/run:/var/run:ro
      - /sys:/sys:ro
      - /var/lib/docker/:/var/lib/docker:ro
    ports: ["127.0.0.1:8080:8080"]

  nvidia-exporter:
    image: nvidia/dcgm-exporter:latest
    restart: unless-stopped
    runtime: nvidia
    cap_add: ["SYS_ADMIN"]
    ports: ["127.0.0.1:9400:9400"]

volumes:
  promdata:
  grafanadata:
```
```yaml
# ~/docker/monitoring/prometheus.yml
global:
  scrape_interval: 15s
scrape_configs:
  - job_name: node
    static_configs: [{ targets: ['localhost:9100'] }]
  - job_name: cadvisor
    static_configs: [{ targets: ['localhost:8080'] }]
  - job_name: dcgm
    static_configs: [{ targets: ['localhost:9400'] }]
```
```bash
cd ~/docker/monitoring && GRAFANA_PASSWORD=strong docker compose up -d
# Grafana: http://ai-server.local:3001  (import dashboards: Node Exporter Full = 1860, cAdvisor, DCGM)
```
- **node-exporter** → host CPU/RAM/disk/network/temps.
- **cAdvisor** → per-container CPU/mem/IO.
- **dcgm-exporter** → GPU metrics (utilization, VRAM, temp, power) into Grafana.
- **Disk monitoring:** node-exporter surfaces `node_filesystem_avail_bytes`; add a Grafana alert at, say, 85% full. The §18 `monitor-disk.sh` gives you the same as a quick cron.
- **Temperature:** node-exporter exposes `node_hwmon_temp_celsius`; GPU temp via DCGM. Alert on thresholds.

*Is this overkill for a laptop?* For daily use, the CLI tools are plenty — spin up the Prometheus stack when you want dashboards, history, or you're practicing observability (useful for your MLOps/SIEM interests). It idles cheaply and you can `docker compose down` when not needed.

---

## 12. Remote Access

**Golden rule: never port-forward SSH (or anything) directly to the internet.** Especially on a typical Bangladeshi home connection you're often behind **CGNAT**, so inbound port-forwarding won't even work — which is exactly why the mesh-VPN / tunnel approach is the right architecture, not just the safe one.

### 12.1 Tailscale — primary path for SSH/admin/dev (works behind CGNAT)
```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
# Optional niceties:
sudo tailscale up --ssh                 # let Tailscale broker SSH (identity-based, no keys to manage)
sudo tailscale set --advertise-exit-node   # if you ever want to route traffic through home
tailscale ip -4                          # your 100.x.y.z tailnet IP
```
- Installs a **WireGuard-based mesh VPN**. Every device you enroll (Windows laptop, phone, this server) can reach each other by tailnet IP or **MagicDNS** name (`ai-server`), from anywhere, with no open ports.
- **Tailscale SSH** (`--ssh`) can handle SSH auth via your Tailscale identity + ACLs, so you don't even manage `authorized_keys` for remote access.
- **ACLs:** in the Tailscale admin console, restrict who/what can reach which ports — least privilege for your tailnet.
- This is your remote **SSH, Remote-VS-Code, remote-Docker, remote-Ollama, remote-API** transport. Everything below rides on it.

### 12.2 Cloudflare Tunnel — for public-facing web services
Use this when you want a service reachable by a real **URL** (share Open WebUI, expose a FastAPI demo) without opening ports:
```bash
# Install cloudflared, then authenticate to your Cloudflare account/domain:
cloudflared tunnel login
cloudflared tunnel create ai-server
# Map a hostname to a local service, e.g. Open WebUI on :3000:
cloudflared tunnel route dns ai-server app.yourdomain.com
# ~/.cloudflared/config.yml points the tunnel at http://localhost:3000, then:
cloudflared tunnel run ai-server
```
- Outbound-only tunnel to Cloudflare's edge → also **CGNAT-proof**.
- **Protect it with Cloudflare Access** (Zero Trust): require your Google/GitHub login or a one-time PIN before anyone reaches the app. This is what makes exposing a web app safe.
- **Tailscale vs Cloudflare Tunnel:** Tailscale = private mesh for *you and your devices* (SSH, admin, dev). Cloudflare Tunnel = public, auth-gated *web endpoints* by URL. Use both for their strengths.

### 12.3 Remote VS Code
Remote-SSH (from §9.2) over Tailscale: `Host ai-server` in `~/.ssh/config` resolves to the tailnet name/IP → same one-click connect from anywhere.

### 12.4 Remote Docker
```bash
# From your client, control the server's Docker over SSH (no exposed API):
docker context create ai-server --docker "host=ssh://rakibul@ai-server"
docker context use ai-server
docker ps        # now hitting the server's daemon, encrypted over SSH/Tailscale
```
*Why:* an SSH-based context is secure by default. **Never** expose `tcp://…:2375/2376` — an open Docker API is instant root on the host.

### 12.5 Remote Ollama / APIs
- Keep Ollama bound to LAN/Tailnet only. From a remote device on your tailnet: `OLLAMA_HOST=http://ai-server:11434`.
- FastAPI/other APIs: reach them over Tailscale (private) or expose a specific one via Cloudflare Tunnel + Access (public, auth-gated). Don't `ufw allow` app ports to the whole internet.

### 12.6 Best practices recap
- Private/admin traffic → **Tailscale**. Public web → **Cloudflare Tunnel + Access**.
- Auth on **everything** (Open WebUI, pgAdmin, Grafana). No unauthenticated service, ever, beyond localhost.
- Tailscale **ACLs** = least privilege. Rotate/remove devices you stop using.
- The laptop won't be 24/7 (power/load-shedding) — fine; Tailscale reconnects automatically when it comes back online. If you want it reachable through outages, put it on a **UPS** (you've scoped power backup before — a small UPS covers the router + laptop long enough to ride short cuts).

---

## 13. Performance Optimization

Small, targeted tweaks — not cargo-cult. Each with its reason.

### 13.1 Filesystem mount options (SSD longevity)
Add `noatime` to your root mount to stop writing an access timestamp on every read:
```bash
sudo cp /etc/fstab /etc/fstab.bak
sudoedit /etc/fstab
#   change:  UUID=... /  ext4  errors=remount-ro 0 1
#   to:      UUID=... /  ext4  noatime,errors=remount-ro 0 1
```
*Why:* fewer needless writes = less SSD wear and a hair more speed. `relatime` (the default) is already fine; `noatime` goes further. Safe for dev workloads.

### 13.2 Kernel/sysctl tuning
```bash
sudo tee /etc/sysctl.d/99-tuning.conf > /dev/null << 'CONF'
# Swap only when really needed (plenty of RAM):
vm.swappiness = 10
# Reclaim cached inode/dentry less aggressively:
vm.vfs_cache_pressure = 50
# File watchers for VS Code / Node / webpack — the classic "ENOSPC: watchers" fix:
fs.inotify.max_user_watches = 524288
fs.inotify.max_user_instances = 512
# Bigger networking backlogs if you serve APIs:
net.core.somaxconn = 1024
CONF
sudo sysctl --system
```
- **`fs.inotify.max_user_watches`** is the one you'll thank me for — the default is too low and large JS/Python projects hit "unable to watch for file changes."
- **`vm.swappiness=10`** biases toward keeping working set in RAM (you have 24 GB) and using swap sparingly on the SSD.

### 13.3 ZRAM (compressed RAM swap)
```bash
sudo apt install -y zram-tools
# /etc/default/zramswap: set PERCENT=50 (uses ~half of RAM, compressed)
echo -e 'ALGO=zstd\nPERCENT=50' | sudo tee /etc/default/zramswap
sudo systemctl restart zramswap
swapon --show     # you'll see /dev/zram0 ahead of /swapfile (higher priority)
```
*Why:* ZRAM gives you fast, compressed swap in RAM before touching the SSD swapfile — better latency under memory pressure and fewer disk writes. Great fit for CPU-offloaded LLMs and many containers. (With ZRAM active, some tune `vm.swappiness` *up*, but 10 is a safe general default; raise toward 100 if you rely heavily on ZRAM.)

### 13.4 I/O scheduler (NVMe)
```bash
cat /sys/block/nvme0n1/queue/scheduler     # typically: [none] mq-deadline
```
*Why leave it:* NVMe SSDs are fastest with **`none`** (no reordering needed — the drive's controller handles parallelism). Ubuntu already sets this for NVMe. Don't "optimize" it to a rotational-disk scheduler.

### 13.5 CPU governor
```bash
# Which governors exist:
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors
# Preferred approach: use power-profiles-daemon (installed by default):
powerprofilesctl set performance     # heavy work on AC
powerprofilesctl set balanced        # everyday
```
- On AC as a "server," **performance** avoids mid-task downclocking; trade-off is heat/fan/power (matters with load-shedding — on battery use **balanced/power-saver**).
- **Intel** modern CPUs use the `intel_pstate` driver (governors `powersave`/`performance` map to EPP hints); **AMD** may use `amd-pstate`. `powerprofilesctl` abstracts this correctly — prefer it over poking `scaling_governor` by hand.
- **TLP** is the alternative for granular battery/thermal rules, but **don't run TLP + power-profiles-daemon together** (conflict). Pick one.

### 13.6 NVIDIA optimization
```bash
sudo nvidia-smi -pm 1               # persistence mode: keeps driver initialized = steadier latency
nvidia-smi -q -d POWER,CLOCK        # inspect power/clock headroom
# If the laptop thermally throttles under sustained load, you can cap power to reduce heat:
# sudo nvidia-smi -pl 60            # (example watts; check your card's min/max first)
```
*Why:* persistence mode removes per-process driver init overhead. On a 4 GB laptop GPU the bigger wins are **VRAM discipline** (small models, modest context) and keeping the intake vents clear — thermals limit sustained clocks more than any setting.

### 13.7 Memory & SSD hygiene
- Keep the SSD **below ~80–85% full** — SSDs slow and wear faster when near-full (fewer free blocks to shuffle).
- TRIM weekly (§4.8), `noatime` (§13.1), swappiness low (§13.2), ZRAM (§13.3) — together these minimize write amplification.
- `earlyoom` (optional): `sudo apt install earlyoom` kills the worst offender *before* the whole system freezes under OOM — pleasant when a run eats all RAM.

---

## 14. Backup Strategy

Follow **3-2-1**: 3 copies, 2 media types, 1 offsite. Split responsibilities:
- **Timeshift** → *system* snapshots (roll back a bad update/config). **Not** your data.
- **Restic** → *data* backups (`~/projects`, `~/university`, DB dumps, models you can't re-download), encrypted + deduplicated, to an external drive **and** cloud.
- **rsync** → simple, fast local mirror when you just want a copy on a USB disk.

### 14.1 Timeshift (system snapshots)
```bash
sudo apt install -y timeshift
# GUI or CLI. Use RSYNC mode (ext4). Configure to snapshot the SYSTEM and EXCLUDE /home.
sudo timeshift --create --comments "post-setup baseline" --tags D
sudo timeshift --list
```
- **Exclude `/home`** (Timeshift's default) — it's for system rollback, not personal data. Keeping `/home` out means snapshots are small and restores don't clobber your work.
- Schedule a few daily/weekly snapshots. **Recovery:** boot the Ubuntu live USB → install/run Timeshift there → restore a snapshot onto the root partition. This un-bricks a bad kernel/driver update.

### 14.2 Restic (encrypted, deduplicated data backups)
```bash
sudo apt install -y restic

# --- Local external drive repo ---
export RESTIC_REPOSITORY=/media/rakibul/BACKUP/restic
export RESTIC_PASSWORD_FILE=$HOME/.restic-pass       # a file containing a strong passphrase (chmod 600)
restic init
restic backup ~/projects ~/university ~/backups/db ~/scripts \
  --exclude-file=$HOME/.restic-excludes             # e.g. node_modules, .venv, __pycache__
restic snapshots
restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune

# --- Offsite cloud repo (Backblaze B2 / S3) ---
# export RESTIC_REPOSITORY="s3:s3.amazonaws.com/your-bucket"  (+ AWS keys) OR b2 backend
# restic init && restic backup ...   (same commands, different repo)
```
```text
# ~/.restic-excludes
**/node_modules
**/.venv
**/__pycache__
**/.git/objects       # optional
~/models/hf           # re-downloadable; skip to save space
```
- **Why Restic:** content-addressed dedup (only changed blocks stored), client-side encryption (safe on cloud), snapshots, easy restore: `restic restore latest --target /tmp/restore`.
- Automate with a systemd timer or the `backup-projects.sh` in §18; point it at the external drive daily and the cloud repo weekly. Don't back up what you can re-download (HF models, apt packages).

### 14.3 rsync (quick local mirror)
```bash
rsync -aAXH --info=progress2 --delete \
  --exclude={'node_modules','.venv','__pycache__'} \
  ~/projects/ /media/rakibul/BACKUP/projects-mirror/
```
*Why:* dead-simple, inspectable copy on a USB disk. No dedup/encryption, but instant to browse. Good as a third, casual copy.

### 14.4 Recovery playbook (know this *before* you need it)
- **Bad update/driver:** boot live USB → Timeshift restore.
- **Deleted/corrupted files:** `restic restore` the relevant snapshot.
- **Whole-disk failure:** reinstall Ubuntu → restore `~` from Restic → `docker compose up` your stacks → re-pull models. Because your infra is code (compose files, dotfiles, scripts in git), rebuild is hours, not days.
- **Test a restore occasionally** — an untested backup is a hope, not a backup.

---

## 15. Cybersecurity Toolkit

What each tool is and when you'd reach for it. **Legal/ethical:** only use these against systems you own or are explicitly authorized to test.

| Tool | What it is / when you use it | Install |
|---|---|---|
| **Wireshark** | GUI packet capture & deep protocol analysis. Inspect a handshake, debug why a service won't connect, learn how protocols really behave on the wire. | `sudo apt install wireshark` (say **Yes** to let non-root capture); `sudo usermod -aG wireshark $USER` |
| **Nmap** | Host discovery + port/service/OS scanning. Map what's listening on a host/subnet, verify your own firewall, recon in a pentest. | `sudo apt install nmap` |
| **Burp Suite Community** | Intercepting proxy for web-app testing (intercept, modify, repeat requests). Community lacks the active scanner but is the standard for manual web testing. | Download the Linux installer from portswigger.net (Java-based) |
| **OWASP ZAP** | Open-source web-app scanner/proxy — includes an **active scanner** (unlike Burp Community). Automated + manual web vuln testing. | Download from zaproxy.org (or `snap install zaproxy`) |
| **OSQuery** | Exposes the OS as **SQL tables** (processes, sockets, users, packages, file hashes). Endpoint visibility, threat hunting, compliance — *directly your capstone*. | `export OSQUERY_KEY=...` per osquery.io apt instructions, or grab the `.deb` |
| **Volatility 3** | Memory forensics — analyze a RAM dump to find hidden processes, injected code, network artifacts, credentials. Incident response / malware analysis. | `pipx install volatility3` (Python) |
| **Autopsy** | GUI disk-forensics platform over The Sleuth Kit — timeline analysis, file recovery, keyword search on disk images. | Download from sleuthkit.org (or run in a VM) |
| **Hashcat** | GPU-accelerated password *recovery/cracking*. Your RTX 3050 can run it (4 GB limits some large attacks). CTFs, testing your own password strength, recovering your own hashes. | `sudo apt install hashcat`; verify GPU: `hashcat -I` |
| **John the Ripper** (jumbo) | CPU-based password cracker with huge format support and handy `*2john` extractors (zip2john, ssh2john…). Complements Hashcat. | `sudo apt install john` (jumbo build recommended from source for more formats) |
| **YARA** | Pattern-matching engine to **identify/classify malware** by rules (strings/bytes/conditions). Threat hunting, IR triage, scanning files/memory. | `sudo apt install yara` |
| **Suricata** | High-performance **IDS/IPS + network security monitoring** — signature-based alerting, protocol logging, file extraction from traffic. | `sudo apt install suricata`; update rules: `sudo suricata-update` |
| **Zeek** (formerly Bro) | Network security **monitoring framework** — turns traffic into rich structured logs (conn, dns, http, ssl, files) for analysis/threat hunting. Complements Suricata (Zeek = visibility/logs, Suricata = alerts). | `sudo apt install zeek` (or from the OpenSUSE OBS Zeek repo for latest) |

**Practical notes:**
- Run **Suricata/Zeek** as *learning* deployments here; a laptop that isn't 24/7 isn't a real sensor, but it's perfect for building detections and feeding your SIEM/OSQuery work.
- Keep offensive tooling and captures in a dedicated area (`~/projects/security/`) and consider a **VM/VirtualBox** for detonating anything sketchy — never analyze live malware on your host.
- These pair naturally with your MSc capstone (OSQuery + AI-augmented compliance) and SIEM interests — YARA rules, OSQuery packs, and Zeek logs are exactly the kind of telemetry you'd feed an analysis pipeline.

---

## 16. AI Development Toolkit

Install these **per project with `uv`** (or Poetry) inside a venv — never system-wide. Example bootstrap:
```bash
mkdir -p ~/projects/rag-demo && cd ~/projects/rag-demo
uv venv && source .venv/bin/activate
uv pip install langchain llama-index transformers sentence-transformers chromadb faiss-cpu jupyterlab pandas opencv-python pytesseract mlflow
# PyTorch with CUDA (wheels bundle the CUDA runtime — no system CUDA needed):
uv pip install torch --index-url https://download.pytorch.org/whl/cu124
# System package Tesseract needs the engine + language data:
sudo apt install -y tesseract-ocr tesseract-ocr-eng
```

| Library | Why it's useful | 4 GB-VRAM note |
|---|---|---|
| **LangChain** | Framework for LLM apps — chains, tools, agents, memory, integrations. Orchestrates your RAG/agent pipelines. | CPU-side glue; no VRAM concern. |
| **LlamaIndex** | Data framework for **RAG** — ingest/chunk/index your documents and retrieve context for the LLM. | Pairs with local embeddings + Chroma; light on GPU. |
| **Transformers** (HF) | Load/run/fine-tune thousands of models; the backbone of the HF ecosystem. | Inference of small models fits; full fine-tunes of big models won't — use LoRA/QLoRA or the cloud. |
| **vLLM** | High-throughput inference server (PagedAttention) for production serving. | **Effectively too big for 4 GB** — use Ollama/llama.cpp locally, vLLM on a rented/cloud GPU. |
| **MLflow** | Experiment tracking, params/metrics/artifacts, model registry — your MLOps spine. | CPU service; run it as a local server or in Docker. |
| **JupyterLab** | Interactive notebooks for exploration, EDA, prototyping. | Use for dev; heavy training still constrained by VRAM. |
| **Pandas** | The dataframe workhorse for data wrangling/analysis. | CPU/RAM bound — your 24 GB helps here. |
| **PyTorch** | Primary deep-learning framework (research + most LLM tooling). | Install the **cu124** wheel; small-model training/inference OK, large training → cloud. |
| **TensorFlow** | Alternative DL framework; needed for some models/legacy code/TFLite. | `pip install tensorflow` (GPU support included on Linux); same VRAM limits. |
| **FAISS** | Fast vector similarity search (ANN) for retrieval at scale. | `faiss-cpu` is plenty for local RAG; `faiss-gpu` needs more VRAM/effort. |
| **ChromaDB** | Batteries-included local **vector database** — easiest path for RAG storage/retrieval. | Runs on CPU; great default for your RAG work. |
| **Sentence-Transformers** | Produces text **embeddings** for semantic search/RAG/clustering. | Small embedding models run fine on your GPU or CPU. |
| **OpenCV** | Classical computer vision — image/video processing, preprocessing for OCR/vision models. | CPU; no VRAM issue. |
| **Tesseract OCR** (`pytesseract`) | OCR engine to extract text from images/scans — feeds your OCR/document pipelines. | CPU; install `tesseract-ocr` + language packs via apt. |

**Guiding principles:**
- **One venv per project**, pinned in `pyproject.toml`/`requirements.txt`, so environments are reproducible and don't collide.
- **GPU frameworks:** match the CUDA build via pip wheels (`cu124`), which ship their own runtime — this is why you don't need the system CUDA toolkit (§4.4).
- For anything that exceeds 4 GB VRAM (big fine-tunes, vLLM serving, large-batch inference), **burst to AWS** — keep local for iteration, cloud for scale. This is the pragmatic MLOps pattern on modest hardware.

---

## 17. Final Folder Structure

Single-user server → your home directory is the root of everything. Clean, predictable, backup-aware:

```text
/home/rakibul/
├── projects/            # Git repos, one dir per project (code lives here)
│   ├── ai/              #   RAG, agents, ML experiments
│   ├── backend/         #   FastAPI services
│   ├── security/        #   capstone, OSQuery packs, YARA rules, pentest notes
│   └── university/      #   (symlink or keep separate — see below)
├── docker/              # Compose stacks, one dir per stack (+ .env, git-ignored)
│   ├── data-stack/      #   postgres/redis/pgadmin
│   ├── monitoring/      #   prometheus/grafana/exporters
│   └── open-webui/
├── models/              # Big model artifacts (point OLLAMA_MODELS / HF_HOME here)
│   ├── ollama/
│   └── hf/
├── datasets/            # Raw + processed data (large; excluded from cloud backup if re-derivable)
├── scripts/             # Automation (§18); add to PATH
├── logs/                # Output from your scripts/cron jobs
├── backups/             # Local staging: db dumps, restic cache, quick exports
│   └── db/
├── research/            # Papers, notes, reading, scratch experiments
└── university/          # MSc coursework + capstone deliverables
```
Set it up:
```bash
mkdir -p ~/projects/{ai,backend,security} ~/docker ~/models/{ollama,hf} \
  ~/datasets ~/scripts ~/logs ~/backups/db ~/research ~/university
echo 'export PATH="$HOME/scripts:$PATH"' >> ~/.bashrc && source ~/.bashrc
```
**Conventions & why:**
- **Code in `projects/`, infra in `docker/`, data in `models/`+`datasets/`** — separates what's in git (code, compose files) from what's big/generated (models, data). Backups then target the right things cheaply.
- **`scripts/` on `PATH`** so your automation runs from anywhere by name.
- **`.env` files live beside their compose stack, git-ignored, `chmod 600`.** Secrets never enter a repo.
- If you later expose shared services, `/srv` or `/data` are the FHS-correct spots — but for a single admin, `~` keeps everything under one backup umbrella and one permission model.

---

## 18. Automation Scripts

Ready-to-use Bash scripts (also provided as separate files alongside this guide). Each uses `set -euo pipefail` (fail fast, catch unset vars, catch pipe failures), logs to `~/logs/`, and is safe to run from cron/systemd timers. Put them in `~/scripts`, then `chmod +x ~/scripts/*.sh`.

> **Scheduling:** either `crontab -e` or systemd timers. A sample crontab is at the end of this section.

### `update.sh` — full system + ecosystem update
```bash
#!/usr/bin/env bash
set -euo pipefail
LOG="$HOME/logs/update-$(date +%F).log"
mkdir -p "$HOME/logs"
echo "=== System update $(date) ===" | tee -a "$LOG"
sudo apt update            2>&1 | tee -a "$LOG"
sudo apt full-upgrade -y   2>&1 | tee -a "$LOG"
sudo apt autoremove --purge -y 2>&1 | tee -a "$LOG"
sudo apt autoclean         2>&1 | tee -a "$LOG"
command -v snap >/dev/null && sudo snap refresh 2>&1 | tee -a "$LOG" || true
command -v flatpak >/dev/null && flatpak update -y 2>&1 | tee -a "$LOG" || true
echo "Reboot required?"; [ -f /var/run/reboot-required ] && echo "  YES — reboot when convenient" | tee -a "$LOG" || echo "  no" | tee -a "$LOG"
```

### `clean-logs.sh` — reclaim space from logs/caches
```bash
#!/usr/bin/env bash
set -euo pipefail
LOG="$HOME/logs/clean-$(date +%F).log"
mkdir -p "$HOME/logs"
echo "=== Cleanup $(date) ===" | tee -a "$LOG"
sudo journalctl --vacuum-time=14d 2>&1 | tee -a "$LOG"   # keep 2 weeks of journal
sudo apt clean 2>&1 | tee -a "$LOG"
if command -v docker >/dev/null; then
  docker system prune -f 2>&1 | tee -a "$LOG"            # dangling images/containers/networks
  docker builder prune -f 2>&1 | tee -a "$LOG"
fi
# Trim your own old script logs (>30 days):
find "$HOME/logs" -name '*.log' -mtime +30 -delete
echo "Done." | tee -a "$LOG"
```

### `backup-projects.sh` — Restic backup of code + DB dumps
```bash
#!/usr/bin/env bash
set -euo pipefail
export RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-/media/rakibul/BACKUP/restic}"
export RESTIC_PASSWORD_FILE="$HOME/.restic-pass"
LOG="$HOME/logs/backup-$(date +%F).log"
mkdir -p "$HOME/logs" "$HOME/backups/db"
echo "=== Backup $(date) ===" | tee -a "$LOG"
# Dump Postgres first (if the container is up):
if docker ps --format '{{.Names}}' | grep -q '^postgres$'; then
  docker exec postgres pg_dumpall -U rakibul > "$HOME/backups/db/all-$(date +%F).sql"
fi
restic backup "$HOME/projects" "$HOME/university" "$HOME/scripts" "$HOME/backups/db" \
  --exclude-file="$HOME/.restic-excludes" 2>&1 | tee -a "$LOG"
restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune 2>&1 | tee -a "$LOG"
restic check 2>&1 | tee -a "$LOG"
```

### `restart-docker.sh` — restart the daemon or specific stacks
```bash
#!/usr/bin/env bash
set -euo pipefail
if [ "${1:-daemon}" = "daemon" ]; then
  sudo systemctl restart docker
  echo "Docker daemon restarted."
else
  # Usage: restart-docker.sh ~/docker/data-stack
  cd "$1"; docker compose down && docker compose up -d
  echo "Restarted stack in $1"
fi
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
```

### `health-check.sh` — one-screen system dashboard
```bash
#!/usr/bin/env bash
set -uo pipefail
line(){ printf '\n\033[1;36m== %s ==\033[0m\n' "$1"; }
line "Uptime / Load";        uptime
line "Memory";               free -h
line "Disk (root)";          df -h / | tail -1
line "Top 5 RAM procs";      ps -eo pid,comm,%mem --sort=-%mem | head -6
line "Disk health (NVMe)";   sudo smartctl -H /dev/nvme0n1 2>/dev/null | grep -i 'overall\|used\|spare' || echo "smartctl n/a"
line "Temperatures";         sensors 2>/dev/null | grep -iE 'Package|Core 0|temp1' || echo "sensors n/a"
line "GPU";                  nvidia-smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader 2>/dev/null || echo "nvidia-smi n/a"
line "Docker containers";    docker ps --format 'table {{.Names}}\t{{.Status}}' 2>/dev/null || echo "docker n/a"
line "Failed services";      systemctl --failed --no-legend || true
line "Listening ports";      ss -tulpn 2>/dev/null | grep LISTEN | awk '{print $1,$5}'
```

### `monitor-disk.sh` — alert when root fills up
```bash
#!/usr/bin/env bash
set -euo pipefail
THRESHOLD=85
USE=$(df / | awk 'NR==2{gsub("%","",$5); print $5}')
if [ "$USE" -ge "$THRESHOLD" ]; then
  MSG="[ai-server] Disk at ${USE}% (>=${THRESHOLD}%)"
  echo "$MSG" | tee -a "$HOME/logs/disk-alerts.log"
  command -v notify-send >/dev/null && notify-send "Disk warning" "$MSG" || true
fi
```

### `monitor-gpu.sh` — GPU snapshot / VRAM guard
```bash
#!/usr/bin/env bash
set -euo pipefail
read -r UTIL MUSED MTOTAL TEMP < <(nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits | tr ',' ' ')
echo "GPU util=${UTIL}%  VRAM=${MUSED}/${MTOTAL}MiB  temp=${TEMP}C"
# Warn if VRAM nearly full (tight on 4 GB) or hot:
[ "$MUSED" -ge $((MTOTAL*90/100)) ] && echo "WARN: VRAM >90% — expect CPU offload/slowdown"
[ "$TEMP" -ge 80 ] && echo "WARN: GPU temp high (${TEMP}C)"
```

### `monitor-ram.sh` — alert on high memory use
```bash
#!/usr/bin/env bash
set -euo pipefail
THRESHOLD=90
USE=$(free | awk '/Mem:/ {printf "%.0f", $3/$2*100}')
echo "RAM used: ${USE}%"
if [ "$USE" -ge "$THRESHOLD" ]; then
  echo "[ai-server] RAM at ${USE}%" | tee -a "$HOME/logs/ram-alerts.log"
  command -v notify-send >/dev/null && notify-send "RAM warning" "RAM at ${USE}%" || true
fi
```

### `monitor-temp.sh` — CPU/GPU thermal check
```bash
#!/usr/bin/env bash
set -euo pipefail
CPU=$(sensors 2>/dev/null | grep -m1 -iE 'Package id 0|Tctl' | grep -oE '[0-9]+\.[0-9]+' | head -1)
GPU=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | head -1)
echo "CPU=${CPU:-n/a}C  GPU=${GPU:-n/a}C"
awk -v c="${CPU:-0}" 'BEGIN{ if (c+0 >= 90) print "WARN: CPU hot" }'
[ "${GPU:-0}" -ge 85 ] 2>/dev/null && echo "WARN: GPU hot"
```

### Sample crontab (`crontab -e`)
```cron
# m h  dom mon dow  command
0  4  *  *  0   $HOME/scripts/update.sh            # weekly Sunday 4am
30 4  *  *  0   $HOME/scripts/clean-logs.sh        # weekly cleanup
0  2  *  *  *   $HOME/scripts/backup-projects.sh   # nightly 2am
*/15 * *  *  *  $HOME/scripts/monitor-disk.sh      # every 15 min
*/15 * *  *  *  $HOME/scripts/monitor-ram.sh
```
*Why cron here:* these are simple, time-based jobs — cron is the least-friction fit. For anything needing dependencies, retries, or logging niceties, promote it to a **systemd timer** later.

---

## 19. Production Checklist

Final go-live pass. Tick each before you call it "server-grade."

**Security**
- [ ] Secure Boot **on**; NVIDIA module signed/MOK-enrolled
- [ ] SSH: key-only auth, `PermitRootLogin no`, `AllowUsers` set, `sshd -t` clean
- [ ] Fail2Ban active on `sshd`
- [ ] UFW: default-deny inbound; only needed ports open (SSH; services LAN/Tailnet-scoped)
- [ ] unattended-upgrades enabled (security)
- [ ] auditd running with baseline rules
- [ ] No service exposed to the internet directly; secrets in git-ignored `.env` (chmod 600)

**Performance**
- [ ] `noatime` on root; TRIM timer enabled
- [ ] `vm.swappiness=10`, inotify watches raised; ZRAM active
- [ ] NVMe scheduler `none`; power-profiles set appropriately (perf on AC)
- [ ] NVIDIA persistence mode on; `nvidia-smi` healthy
- [ ] SSD < ~80% full

**Reliability**
- [ ] Containers set `restart: unless-stopped`
- [ ] Docker log rotation configured (`max-size`/`max-file`)
- [ ] earlyoom installed (optional) to avoid hard freezes
- [ ] UPS covering router + laptop for short power cuts (load-shedding)

**Maintainability**
- [ ] Folder structure in place; `scripts/` on PATH, all `chmod +x`
- [ ] Dotfiles/compose files/scripts in a **git repo** (rebuild-as-code)
- [ ] Per-project venvs via `uv`; system Python untouched
- [ ] Update/clean scripts scheduled

**Backup**
- [ ] Timeshift snapshots scheduled (system, `/home` excluded)
- [ ] Restic to external drive (daily) **and** cloud (weekly), excludes set
- [ ] A restore has been **tested** at least once
- [ ] DB dump job running and included in Restic

**Monitoring**
- [ ] CLI tools installed (htop/btop/nvtop/sensors/smartctl)
- [ ] `health-check.sh` works; disk/RAM/temp/GPU monitors scheduled
- [ ] (Optional) Prometheus+Grafana stack with node/cAdvisor/DCGM exporters

**Remote Access**
- [ ] Tailscale up; MagicDNS name resolves; ACLs least-privilege
- [ ] Remote-SSH VS Code works over the tailnet
- [ ] Docker remote **context over SSH** (no exposed TCP API)
- [ ] Any public web service via Cloudflare Tunnel **+ Access** (auth-gated), not a raw port
- [ ] Ollama/pgAdmin/Grafana bound to localhost/LAN/Tailnet only

**AI Readiness**
- [ ] `nvidia-smi` sees the RTX 3050; GPU works inside Docker (`--gpus all`)
- [ ] Ollama running small models on GPU; `OLLAMA_MODELS`/`HF_HOME` on roomy paths
- [ ] Open WebUI up and authenticated
- [ ] PyTorch (cu124 wheel) detects CUDA in a project venv (`torch.cuda.is_available()`)
- [ ] Clear plan for >4 GB jobs → burst to AWS/cloud GPU

---

### Closing notes / sensible defaults you can skip-and-return to
- The **Prometheus stack, auditd rules, Suricata/Zeek** are "grow into it" pieces — install the essentials first (drivers, Docker, Ollama, SSH hardening, backups), get productive, then layer the observability/forensics on as your capstone and interests demand.
- Because everything here is **infrastructure-as-code** (compose files, dotfiles, these scripts, all in git), a full rebuild after a disk failure is a few hours: reinstall → restore `~` → `docker compose up` → re-pull models.
- Re-run the **health check** after any big change, and **test a restore** quarterly. Those two habits catch 90% of "server rot."

*Built for: Md Rakibul Hasan Molla — AI Engineer, Backend Developer, MSc Cybersecurity.*
