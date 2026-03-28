#!/bin/bash
# =============================================================================
# 02-tailscale-setup.sh — Install and configure Tailscale
# Run AFTER reboot (if cmdline.txt was modified for cgroups)
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

echo -e "${GREEN}[1/4] Installing Tailscale...${NC}"
curl -fsSL https://tailscale.com/install.sh | sh

# =============================================================================
# Start Tailscale
# Key flags:
#   --advertise-routes: exposes k3s pod/service CIDRs to the Tailscale network
#   --accept-routes:    receive routes advertised by other Tailscale nodes
#   --hostname:         friendly name shown in the Tailscale admin panel
# =============================================================================
echo -e "${GREEN}[2/4] Starting Tailscale — follow the authentication link in the browser...${NC}"

sudo tailscale up \
    --advertise-routes=10.42.0.0/16,10.43.0.0/16 \
    --accept-routes \
    --hostname=rpi5-homeserver

echo "Waiting for Tailscale authentication... (press Enter after authenticating in the browser)"
read -r

TAILSCALE_IP=$(tailscale ip -4)
echo -e "${GREEN}Tailscale IP: ${TAILSCALE_IP}${NC}"

# =============================================================================
# Restrict SSH to the Tailscale interface
# =============================================================================
echo -e "${GREEN}[3/4] Restricting SSH to Tailscale interface...${NC}"
echo -e "${RED}WARNING: After this step, SSH will only work over Tailscale!${NC}"
echo "Do you have an active Tailscale session open? (y/N)"
read -r CONFIRM

if [[ "$CONFIRM" =~ ^[Yy]$ ]]; then
    # Update SSH config to listen only on the Tailscale interface
    sudo sed -i "s/# ListenAddress <TAILSCALE_IP>/ListenAddress ${TAILSCALE_IP}/" \
        /etc/ssh/sshd_config.d/99-hardening.conf

    # Remove temporary LAN rules, allow SSH only via Tailscale
    sudo ufw delete allow from 192.168.0.0/16 to any port 22
    sudo ufw allow in on tailscale0 to any port 22 comment "SSH via Tailscale"
    sudo ufw allow from 100.64.0.0/10 to any port 22 comment "SSH via Tailscale CGNAT"

    # Restrict k3s API to Tailscale
    sudo ufw delete allow from 192.168.0.0/16 to any port 6443
    sudo ufw allow in on tailscale0 to any port 6443 comment "k3s API via Tailscale"
    sudo ufw allow from 100.64.0.0/10 to any port 6443 comment "k3s API via Tailscale CGNAT"

    sudo ufw reload
    sudo systemctl restart ssh

    echo -e "${GREEN}SSH successfully restricted to Tailscale!${NC}"
    echo -e "${YELLOW}Connect with: ssh user@${TAILSCALE_IP}${NC}"
else
    echo -e "${YELLOW}SSH restriction skipped. Run manually once connected via Tailscale.${NC}"
fi

# =============================================================================
# Save Tailscale config for subsequent scripts
# =============================================================================
echo -e "${GREEN}[4/4] Saving configuration...${NC}"
cat > /tmp/tailscale-config.env <<EOF
TAILSCALE_IP=${TAILSCALE_IP}
EOF

echo -e "${GREEN}=====================================${NC}"
echo -e "${GREEN}Tailscale configured!${NC}"
echo -e "Tailscale IP: ${YELLOW}${TAILSCALE_IP}${NC}"
echo -e "${YELLOW}Next step: scripts/03-k3s-install.sh${NC}"
echo ""
echo "ACTION REQUIRED in the Tailscale admin panel (https://login.tailscale.com/admin):"
echo "  1. Approve advertised routes: 10.42.0.0/16 and 10.43.0.0/16"
echo "  2. Disable Key Expiry for this device (server must stay online indefinitely)"
echo "  3. Apply ACL policy from tailscale/acl-policy.hujson"
