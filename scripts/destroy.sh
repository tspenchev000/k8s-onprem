#!/usr/bin/env bash
# Delete the cluster VMs from Proxmox, or with "ad" only the AD and Keycloak VMs.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${PROXMOX_VE_ENDPOINT:?source ~/.proxmox.env first}"

case "${1:-cluster}" in
  cluster)
    terraform -chdir=terraform destroy
    rm -f kubeconfig/admin.conf ansible/inventory/auth_provider
    ;;
  ad)
    if [[ "$(cat ansible/inventory/auth_provider 2>/dev/null)" == "ad" ]]; then
      echo "The cluster signs users in through these VMs. Without them only admin.conf works,"
      echo "until you run: deploy.sh entra"
    fi
    var_file=()
    [[ -f terraform/terraform.tfvars ]] && var_file=(-var-file=../terraform.tfvars)
    terraform -chdir=terraform/ad destroy "${var_file[@]}"
    ;;
  *) echo "Usage: $0 [cluster|ad]" >&2; exit 1 ;;
esac
