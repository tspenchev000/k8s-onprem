#!/usr/bin/env bash
# Create the VMs on Proxmox (Terraform) and build the Kubernetes cluster (Ansible).
set -euo pipefail
cd "$(dirname "$0")/.."

step="${1:-all}"
case "$step" in
  all | infra | k8s | entra | ad | cert) ;;
  *) echo "Usage: $0 [all|infra|k8s|entra|ad|cert]" >&2; exit 1 ;;
esac

if [[ "$step" == "all" || "$step" == "infra" || "$step" == "ad" ]]; then
  : "${PROXMOX_VE_ENDPOINT:?source ~/.proxmox.env first}"
  : "${PROXMOX_VE_USERNAME:?source ~/.proxmox.env first}"
  : "${PROXMOX_VE_PASSWORD:?source ~/.proxmox.env first}"
fi

# Which sign-in the cluster uses: entra, ad or none. Written below by "entra" and "ad",
# so that a later "deploy.sh k8s" keeps it. AUTH_PROVIDER overrides it for one run.
provider_file=ansible/inventory/auth_provider
provider="${AUTH_PROVIDER:-$(cat "$provider_file" 2>/dev/null || echo entra)}"
[[ "$provider" =~ ^(entra|ad|none)$ ]] || { echo "Unknown sign-in provider: $provider" >&2; exit 1; }

playbook() { # name provider
  local inventory=(-i inventory/hosts.ini)
  [[ -f ansible/inventory/ad-hosts.ini ]] && inventory+=(-i inventory/ad-hosts.ini)
  (cd ansible && ansible-playbook "${inventory[@]}" -e "auth_provider=$2" "$1")
}

if [[ "$step" == "all" || "$step" == "infra" ]]; then
  terraform -chdir=terraform init -upgrade
  terraform -chdir=terraform apply
fi

if [[ "$step" == "all" || "$step" == "k8s" ]]; then
  playbook site.yml "$provider"
  echo
  echo "Cluster ready. Use it with:"
  echo "  export KUBECONFIG=$(pwd)/kubeconfig/admin.conf"
  echo "  kubectl get nodes -o wide"
fi

if [[ "$step" == "entra" ]]; then
  playbook entra.yml entra
  echo entra > "$provider_file"
  echo
  echo "Entra sign-in enabled. Kubeconfig for users: $(pwd)/kubeconfig/entra-user.conf"
fi

if [[ "$step" == "ad" ]]; then
  [[ -f ansible/inventory/hosts.ini ]] || { echo "Build the cluster first: deploy.sh infra, then deploy.sh k8s" >&2; exit 1; }
  var_file=()
  [[ -f terraform/terraform.tfvars ]] && var_file=(-var-file=../terraform.tfvars)
  terraform -chdir=terraform/ad init -upgrade
  terraform -chdir=terraform/ad apply "${var_file[@]}"
  playbook ad.yml ad
  echo ad > "$provider_file"
  echo
  echo "AD sign-in enabled (Entra sign-in is now off)."
  echo "  Kubeconfig for users:  $(pwd)/kubeconfig/ad-user.conf"
  echo "  Passwords:             ~/.k8s-ad/"
  echo "  Test it:               bash scripts/test-ad.sh --offline"
fi

# After replacing the wildcard certificate in ~/k8s-api-tls.
if [[ "$step" == "cert" ]]; then
  playbook cert.yml "$provider"
fi
