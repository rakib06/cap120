# cap120

<img width="712" height="759" alt="image" src="https://github.com/user-attachments/assets/43ce4fb3-a6fd-404d-8e00-218fbd6a57c5" />


What's in the guide (all 19 sections, each with the "why" and trade-offs): the complete path from Windows pre-flight → partitioning → BIOS → install → hardening → Docker/GPU → AI stack → databases → monitoring → remote access → performance → backups → security & AI toolkits → folder layout → automation → go-live checklist.
A few decisions I made deliberately, since they shape everything else:

4 GB VRAM reality check up front. That card is the binding constraint. The guide is honest about it: 3B-class models run fully on GPU (fast), 7–8B Q4 partially offload to your 24 GB RAM (works, slower), and vLLM/big fine-tunes are cloud-burst territory. Your RAM, not the GPU, is the real asset.
Single big root + 16 GB swapfile rather than a separate /home. On a 512 GB disk with a workload that shifts between Docker images, models, and datasets, a fixed /home boundary just creates a wall one side hits first. Reinstall-safety comes from Timeshift + Restic instead. (Separate-/home layout is included as the alternative if you reinstall often.)
Tailscale as the primary remote path, not port-forwarding. Bangladeshi home connections are usually behind CGNAT, so inbound forwarding often can't work anyway — the mesh-VPN approach is the correct architecture, not just the safe one. Cloudflare Tunnel + Access covers any public web endpoint.
Databases and monitoring as Docker Compose stacks (full compose files included, bound to localhost), matching your container-native workflow.
CUDA toolkit: skip it. Ollama and the PyTorch/TF pip wheels bundle their own runtime; Docker uses the Container Toolkit. You only need system CUDA if you compile kernels yourself — a common source of wasted disk and version pain.

The ai-server-scripts.tar.gz has all 10 scripts (update, clean-logs, backup-projects, restart-docker, health-check, monitor-disk/gpu/ram/temp) — already chmod +x, all using set -euo pipefail, logging to ~/logs/, and syntax-checked. Extract into ~/scripts, add that to your PATH, and the sample crontab in §18 schedules them.
Username rakibul and hostname ai-server are used throughout — swap for your own.
