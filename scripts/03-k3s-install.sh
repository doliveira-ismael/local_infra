#!/bin/bash
# =============================================================================
# 03-k3s-install.sh — Install k3s (lightweight Kubernetes for Raspberry Pi)
# Run AFTER Tailscale is configured
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

# Verify Tailscale is active
TAILSCALE_IP=$(tailscale ip -4 2>/dev/null || echo "")
if [ -z "$TAILSCALE_IP" ]; then
    echo -e "${RED}Tailscale is not active. Run 02-tailscale-setup.sh first.${NC}"
    exit 1
fi

LOCAL_IP=$(hostname -I | awk '{print $1}')
echo -e "${GREEN}Local IP:     ${LOCAL_IP}${NC}"
echo -e "${GREEN}Tailscale IP: ${TAILSCALE_IP}${NC}"

# =============================================================================
# Write k3s configuration (before installation)
# Disable bundled Traefik — it will be deployed via Helm in a later step
# =============================================================================
echo -e "${GREEN}[1/5] Writing k3s configuration...${NC}"
sudo mkdir -p /etc/rancher/k3s

sudo tee /etc/rancher/k3s/config.yaml > /dev/null <<EOF
# k3s server configuration
write-kubeconfig-mode: "0644"

# Add extra TLS SANs so the API server cert is valid from Tailscale and LAN
tls-san:
  - "${LOCAL_IP}"
  - "${TAILSCALE_IP}"
  - "rpi5.local"
  - "kubernetes.local"

# Disable built-in Traefik — deployed via Helm (helm/infrastructure)
disable:
  - traefik

# Flannel backend: vxlan (default). Use wireguard-native to encrypt pod traffic.
flannel-backend: "vxlan"

# Kubelet tuning for Raspberry Pi 5
kubelet-arg:
  - "image-gc-high-threshold=80"
  - "image-gc-low-threshold=70"
  - "max-pods=110"
EOF

# =============================================================================
# Install k3s
# =============================================================================
echo -e "${GREEN}[2/5] Installing k3s...${NC}"
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server" sh -

echo "Waiting for k3s to become ready..."
sleep 15
sudo kubectl wait --for=condition=ready node --all --timeout=120s

# =============================================================================
# Configure kubeconfig
# =============================================================================
echo -e "${GREEN}[3/5] Configuring kubeconfig...${NC}"
mkdir -p ~/.kube
sudo cp /etc/rancher/k3s/k3s.yaml ~/.kube/config
sudo chown "$(id -u):$(id -g)" ~/.kube/config
chmod 600 ~/.kube/config

# Point kubeconfig at the Tailscale IP for remote access
sed -i "s/127.0.0.1/${TAILSCALE_IP}/g" ~/.kube/config
echo "kubeconfig set to Tailscale endpoint: ${TAILSCALE_IP}:6443"

kubectl get nodes -o wide

# =============================================================================
# Install Helm
# =============================================================================
echo -e "${GREEN}[4/5] Installing Helm...${NC}"
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# =============================================================================
# Install Helmfile
# Helmfile orchestrates all Helm releases (infrastructure / security / apps)
# =============================================================================
echo -e "${GREEN}[5/5] Installing Helmfile...${NC}"
HELMFILE_VERSION=$(curl -s https://api.github.com/repos/helmfile/helmfile/releases/latest | grep '"tag_name"' | cut -d'"' -f4)
curl -fsSL "https://github.com/helmfile/helmfile/releases/download/${HELMFILE_VERSION}/helmfile_linux_arm64.tar.gz" \
    | sudo tar -xzf - -C /usr/local/bin helmfile
sudo chmod +x /usr/local/bin/helmfile
helmfile version

# Install helm-diff plugin (required by helmfile)
helm plugin install https://github.com/databus23/helm-diff || true

echo -e "${GREEN}=====================================${NC}"
echo -e "${GREEN}k3s installed successfully!${NC}"
echo ""
echo -e "${YELLOW}Next steps:${NC}"
echo "  1. scripts/04-tunnel-credentials.sh   (get Cloudflare tunnel credentials)"
echo "  2. scripts/05-deploy.sh               (deploy all Helm releases)"
echo ""
echo -e "${YELLOW}To access the cluster from your Mac:${NC}"
echo "  1. brew install kubectl"
echo "  2. scp ${USER}@${TAILSCALE_IP}:~/.kube/config ~/.kube/rpi5-config"
echo "  3. export KUBECONFIG=~/.kube/rpi5-config"
