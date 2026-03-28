#!/bin/bash
# =============================================================================
# 05-deploy.sh — Deploy all Helm releases via Helmfile
#
# Layers are deployed in order:
#   1. infrastructure  (Longhorn, MinIO, Traefik, Cloudflared)
#   2. security        (Authelia, Traefik middlewares)
#   3. apps            (PostgreSQL, Redis, Firefly III)
#
# Run AFTER 04-tunnel-credentials.sh
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

check_prerequisites() {
    echo -e "${GREEN}Checking prerequisites...${NC}"
    local missing=0

    for cmd in kubectl helm helmfile; do
        if ! command -v "$cmd" &>/dev/null; then
            echo -e "${RED}Missing: $cmd${NC}"
            missing=$((missing + 1))
        fi
    done

    if ! kubectl cluster-info &>/dev/null; then
        echo -e "${RED}Cannot reach Kubernetes cluster. Is k3s running?${NC}"
        exit 1
    fi

    if [ "$missing" -gt 0 ]; then
        echo -e "${RED}Install missing tools before continuing.${NC}"
        exit 1
    fi

    echo -e "${GREEN}All prerequisites satisfied.${NC}"
}

deploy_layer() {
    local layer="$1"
    local dir="${REPO_ROOT}/helm/${layer}"

    echo ""
    echo -e "${YELLOW}==============================${NC}"
    echo -e "${YELLOW}Deploying layer: ${layer}${NC}"
    echo -e "${YELLOW}==============================${NC}"

    if [ ! -f "${dir}/helmfile.yaml" ]; then
        echo -e "${RED}Missing: ${dir}/helmfile.yaml${NC}"
        exit 1
    fi

    # Check that required secrets files exist (not just examples)
    if ls "${dir}"/secrets/*.yaml.example &>/dev/null; then
        for example in "${dir}"/secrets/*.yaml.example; do
            real="${example%.example}"
            if [ ! -f "$real" ]; then
                echo -e "${RED}Missing secrets file: ${real}${NC}"
                echo -e "${YELLOW}Copy the .example file and fill in the values:${NC}"
                echo "  cp ${example} ${real}"
                exit 1
            fi
        done
    fi

    cd "${dir}"
    helmfile deps    # Update chart dependencies
    helmfile apply   # Deploy/upgrade all releases in this layer
    cd "${REPO_ROOT}"

    echo -e "${GREEN}Layer '${layer}' deployed successfully.${NC}"
}

# =============================================================================
# Main
# =============================================================================
check_prerequisites

echo ""
echo -e "${GREEN}Starting full stack deployment...${NC}"

deploy_layer infrastructure
deploy_layer security
deploy_layer apps

echo ""
echo -e "${GREEN}=====================================${NC}"
echo -e "${GREEN}All layers deployed successfully!${NC}"
echo -e "${GREEN}=====================================${NC}"
echo ""
echo "Verify pods status:"
echo "  kubectl get pods -A"
echo ""
echo "Verify Longhorn storage:"
echo "  kubectl get storageclass"
echo "  kubectl get nodes -o custom-columns=NAME:.metadata.name,STORAGE:.status.allocatable.storage"
echo ""
echo "Verify services:"
echo "  kubectl get ingress -A"
echo "  kubectl get svc -A"
