#!/usr/bin/env bash
# Delete all cluster VMs from Proxmox.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${PROXMOX_VE_ENDPOINT:?source ~/.proxmox.env first}"
terraform -chdir=terraform destroy
rm -f kubeconfig/admin.conf
