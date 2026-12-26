#!/usr/bin/env bash
# Create the VMs on Proxmox (Terraform) and build the Kubernetes cluster (Ansible).
set -euo pipefail
cd "$(dirname "$0")/.."

step="${1:-all}"
case "$step" in
  all | infra | k8s | entra | ad | vault | unseal | argocd | cert) ;;
  *) echo "Usage: $0 [all|infra|k8s|entra|ad|vault|unseal|argocd|cert]" >&2; exit 1 ;;
esac

if [[ "$step" == "all" || "$step" == "infra" || "$step" == "ad" || "$step" == "vault" ]]; then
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

# The three VMs of AD, Keycloak and Vault, with their own Terraform state.
identity_vms() {
  [[ -f ansible/inventory/hosts.ini ]] || { echo "Build the cluster first: deploy.sh infra, then deploy.sh k8s" >&2; exit 1; }
  local var_file=()
  [[ -f terraform/terraform.tfvars ]] && var_file=(-var-file=../terraform.tfvars)
  terraform -chdir=terraform/ad init -upgrade
  terraform -chdir=terraform/ad apply "${var_file[@]}"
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
  identity_vms
  playbook ad.yml ad
  echo ad > "$provider_file"
  echo
  echo "AD sign-in enabled (Entra sign-in is now off)."
  echo "  Kubeconfig for users:  $(pwd)/kubeconfig/ad-user.conf"
  echo "  Passwords:             ~/.k8s-ad/"
  echo "  Test it:               bash scripts/test-ad.sh --offline"
fi

if [[ "$step" == "vault" ]]; then
  identity_vms
  playbook vault.yml "$provider"
  echo
  echo "Vault is ready. Web console: https://vault.zone21.zoroto.net (user admin)"
  echo "  Password:     ~/.k8s-vault/admin.password"
  echo "  Unseal keys:  ~/.k8s-vault/init.json - back it up now: if it is lost, so are the secrets"
fi

# A Vault node is sealed after every restart.
if [[ "$step" == "unseal" ]]; then
  playbook unseal.yml "$provider"
fi

if [[ "$step" == "argocd" ]]; then
  playbook argocd.yml "$provider"
  echo
  echo "Argo CD is ready: https://argocd.zone21.zoroto.net (user admin). First password:"
  echo "  kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo"
fi

# After replacing the wildcard certificate in ~/k8s-api-tls.
if [[ "$step" == "cert" ]]; then
  playbook cert.yml "$provider"
fi
