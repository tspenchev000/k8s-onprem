#!/usr/bin/env bash
# Delete the cluster VMs from Proxmox, or with "ad" only the AD, Keycloak and Vault VMs,
# or with "monitoring" only the Prometheus and Grafana VM.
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
    if [[ -f ~/.k8s-vault/init.json ]]; then echo "This also deletes Vault with all secrets in it."; fi
    var_file=()
    [[ -f terraform/terraform.tfvars ]] && var_file=(-var-file=../terraform.tfvars)
    terraform -chdir=terraform/ad destroy "${var_file[@]}"
    # The unseal keys are useless now, and would stop deploy.sh vault from creating a new Vault.
    if [[ -f ~/.k8s-vault/init.json ]]; then
      mv ~/.k8s-vault/init.json ~/.k8s-vault/"init.json.destroyed-$(date +%Y%m%d-%H%M%S)"
    fi
    ;;
  monitoring)
    echo "This also deletes all recorded metrics, and dashboards made in the browser."
    var_file=()
    [[ -f terraform/terraform.tfvars ]] && var_file=(-var-file=../terraform.tfvars)
    terraform -chdir=terraform/monitoring destroy "${var_file[@]}"
    ;;
  *) echo "Usage: $0 [cluster|ad|monitoring]" >&2; exit 1 ;;
esac
