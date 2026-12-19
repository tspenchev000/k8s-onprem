#!/usr/bin/env bash
# Create the VMs on Proxmox (Terraform) and build the Kubernetes cluster (Ansible).
set -euo pipefail
cd "$(dirname "$0")/.."

: "${PROXMOX_VE_ENDPOINT:?source ~/.proxmox.env first}"
: "${PROXMOX_VE_USERNAME:?source ~/.proxmox.env first}"
: "${PROXMOX_VE_PASSWORD:?source ~/.proxmox.env first}"

step="${1:-all}"   # all | infra | k8s | entra

if [[ "$step" == "all" || "$step" == "infra" ]]; then
  terraform -chdir=terraform init -upgrade
  terraform -chdir=terraform apply
fi

if [[ "$step" == "all" || "$step" == "k8s" ]]; then
  (cd ansible && ansible-playbook site.yml)
  echo
  echo "Cluster ready. Use it with:"
  echo "  export KUBECONFIG=$(pwd)/kubeconfig/admin.conf"
  echo "  kubectl get nodes -o wide"
fi

if [[ "$step" == "entra" ]]; then
  (cd ansible && ansible-playbook entra.yml)
  echo
  echo "Entra sign-in enabled. Kubeconfig for users: $(pwd)/kubeconfig/entra-user.conf"
fi
