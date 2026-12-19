#!/usr/bin/env bash
# One-time Entra ID setup: app registration + security group. Safe to re-run.
# Needs the Azure CLI, signed in to the right tenant:
#   az login --tenant <tenant> --allow-no-subscriptions
set -euo pipefail

APP_NAME="${APP_NAME:-k8s-onprem}"
GROUP_NAME="${GROUP_NAME:-SG-K8S-PROJECT-A-RO}"

azq() { az "$@" -o tsv | tr -d '\r'; }

tenant_id="$(azq account show --query tenantId)"
echo "Tenant: $tenant_id"
read -rp "Create or update '$APP_NAME' and '$GROUP_NAME' in this tenant? [y/N] " ok
[[ "$ok" == "y" ]] || exit 1

# Public client: PKCE, no client secret. Entra ignores the port for http://localhost.
client_id="$(azq ad app list --filter "displayName eq '$APP_NAME'" --query '[0].appId')"
if [[ -z "$client_id" ]]; then
  client_id="$(azq ad app create --display-name "$APP_NAME" --sign-in-audience AzureADMyOrg \
    --public-client-redirect-uris http://localhost --query appId)"
fi
# Put security group object IDs in the "groups" claim.
az ad app update --id "$client_id" --set groupMembershipClaims=SecurityGroup

sp_id="$(azq ad sp list --filter "appId eq '$client_id'" --query '[0].id')"
[[ -n "$sp_id" ]] || az ad sp create --id "$client_id" -o none

group_id="$(azq ad group list --filter "displayName eq '$GROUP_NAME'" --query '[0].id')"
if [[ -z "$group_id" ]]; then
  group_id="$(azq ad group create --display-name "$GROUP_NAME" --mail-nickname "$GROUP_NAME" --query id)"
fi

cat <<EOF

Put these in ansible/inventory/group_vars/all.yml:
entra_tenant_id: "$tenant_id"
entra_client_id: "$client_id"
entra_project_a_ro_group_id: "$group_id"
EOF
