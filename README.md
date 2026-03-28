# Raspberry Pi 5 — Home Server Stack

## Architecture

```
Internet
    │
    ▼
Cloudflare (DNS + WAF + DDoS protection)
    │
    ▼
Cloudflare Tunnel (cloudflared) ◄── outbound-only, no open ports on router
    │
    ▼
Traefik Ingress Controller  (k3s)
    │
    ├── [PUBLIC]   Middleware: public-chain (secure-headers + Authelia 2FA/TOTP)
    └── [PRIVATE]  Middleware: tailscale-only (IP allowlist: 100.64.0.0/10)

Tailscale (mesh VPN — private access)
    ├── SSH         (only over tailscale0 interface — blocked externally by UFW)
    ├── kubectl     (k3s API via Tailscale IP)
    ├── Longhorn UI (NodePort 30080 — Tailscale only)
    ├── MinIO       (NodePort 30090 — Tailscale only)
    └── Private services (tailscale-only middleware, no 2FA required)
```

## Stack

| Component        | Role                                          | Namespace       | Access         |
|------------------|-----------------------------------------------|-----------------|----------------|
| k3s              | Lightweight Kubernetes (ARM64)                | —               | Tailscale       |
| Traefik          | Ingress controller                            | traefik         | via k3s LB      |
| Longhorn         | Distributed block storage (StorageClass)      | longhorn-system | Tailscale:30080 |
| MinIO            | S3-compatible object store (Longhorn backups) | minio           | Tailscale:30090 |
| Cloudflared      | Cloudflare Tunnel daemon (2 replicas)         | networking      | outbound only   |
| Authelia         | SSO + 2FA/TOTP + session management           | security        | public via CF   |
| PostgreSQL       | Relational DB (authelia + firefly databases)  | apps            | cluster-internal|
| Redis            | Session store for Authelia                    | apps            | cluster-internal|
| Firefly III      | Personal finance manager                      | apps            | public + private|

## Access Flows

### Public service (e.g. `firefly.yourdomain.com`)
```
User → HTTPS → Cloudflare WAF → Tunnel → Traefik
    → Middleware: public-chain
        → secure-headers applied
        → Authelia ForwardAuth (2FA TOTP required)
    → Firefly III
```

### Private service (e.g. Longhorn UI, MinIO console)
```
User → Tailscale → NodePort on Pi (30080 / 30090)
     UFW allows only tailscale0 interface — external IPs blocked
```

### SSH access
```
User → tailscale up → ssh user@<tailscale-ip>
       SSH ListenAddress bound to Tailscale IP only
       UFW: port 22 allowed only on tailscale0 interface
```

### kubectl from Mac
```
Mac → Tailscale → k3s API (port 6443 on Tailscale IP)
      KUBECONFIG points to Tailscale IP TLS SAN
```

## Repository Structure

```
Rpi_server/
├── scripts/
│   ├── 01-os-hardening.sh        OS hardening + Longhorn prerequisites
│   ├── 02-tailscale-setup.sh     Install Tailscale, restrict SSH
│   ├── 03-k3s-install.sh         Install k3s, Helm, Helmfile
│   ├── 04-tunnel-credentials.sh  Create Cloudflare Tunnel, export credentials
│   └── 05-deploy.sh              Deploy all Helm layers in order
│
├── helm/
│   ├── infrastructure/           ← Reusable on any server
│   │   ├── helmfile.yaml         Longhorn, MinIO, Traefik, Cloudflared
│   │   ├── values/               Public chart values
│   │   ├── secrets/              *.yaml.example templates (gitignored when filled)
│   │   └── charts/cloudflared/   Custom Helm chart for cloudflared
│   │
│   ├── security/                 ← Reusable on any server
│   │   ├── helmfile.yaml         Authelia, Traefik middlewares
│   │   ├── values/               Public chart values
│   │   └── secrets/              *.yaml.example templates
│   │
│   └── apps/                     ← Application-specific layer
│       ├── helmfile.yaml          PostgreSQL, Redis, Firefly III
│       ├── values/                Public chart values
│       └── secrets/               *.yaml.example templates
│
└── tailscale/
    └── acl-policy.hujson         Tailscale ACL (apply in admin panel)
```

## Installation Order

```bash
# Step 1: OS hardening + Longhorn prerequisites
bash scripts/01-os-hardening.sh
# Reboot if cmdline.txt was modified for cgroups support

# Step 2: Install and configure Tailscale
bash scripts/02-tailscale-setup.sh
# → Approve routes and disable key expiry in Tailscale admin panel

# Step 3: Install k3s + Helm + Helmfile
bash scripts/03-k3s-install.sh

# Step 4: Create Cloudflare Tunnel credentials
# Edit DOMAIN and TUNNEL_NAME variables first
bash scripts/04-tunnel-credentials.sh

# Step 5: Prepare secrets files (do this before deploy)
for layer in infrastructure security apps; do
  for f in helm/$layer/secrets/*.yaml.example; do
    cp "$f" "${f%.example}"
    echo "Edit: ${f%.example}"
  done
done
# → Fill in all CHANGE_ME values in the copied files

# Step 6: Deploy everything
bash scripts/05-deploy.sh
```

## Personalisation Checklist

- [ ] Replace `yourdomain.com` in all `helm/*/values/*.yaml` files
- [ ] Replace `user@email.com` in `tailscale/acl-policy.hujson`
- [ ] Fill all `CHANGE_ME_*` placeholders in `secrets/*.yaml` files
- [ ] Apply Tailscale ACL in https://login.tailscale.com/admin/acls
- [ ] After MinIO is running: configure Longhorn backup target in Longhorn UI
- [ ] Register TOTP device in Authelia at `https://auth.yourdomain.com`

## Reusing Infrastructure and Security on Another Server

The `helm/infrastructure/` and `helm/security/` layers are intentionally
application-agnostic. To deploy them on a new server:

```bash
cd helm/infrastructure
cp secrets/*.yaml.example secrets/
# Edit secrets files
helmfile apply

cd ../security
cp secrets/*.yaml.example secrets/
# Edit secrets files
helmfile apply
```

Then create your own `helm/apps/helmfile.yaml` with your applications.

## Security Notes

- No router ports need to be opened (Cloudflare Tunnel uses outbound connections)
- SSH is only reachable through the Tailscale encrypted mesh network
- Authelia enforces TOTP on all public-facing services
- Cloudflare WAF + Bot protection active at the edge
- Tailscale ACL controls which devices can reach which services
- All secrets are gitignored — only `.yaml.example` templates are committed
- Longhorn volumes use replication and support encrypted backups to MinIO
