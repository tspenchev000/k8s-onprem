#!/usr/bin/env bash
# One-time Entra ID setup: app registration + security groups. Safe to re-run.
# Needs the Azure CLI, signed in to the right tenant:
#   az login --tenant <tenant> --allow-no-subscriptions
set -euo pipefail

APP_NAME="${APP_NAME:-k8s-onprem}"
RO_GROUP="${RO_GROUP:-SG-K8S-PROJECT-A-RO}"
RW_GROUP="${RW_GROUP:-SG-K8S-PROJECT-A-RW}"
VARS="$(dirname "$0")/../ansible/inventory/group_vars/all.yml"

azq() { az "$@" -o tsv | tr -d '\r'; }

tenant_id="$(azq account show --query tenantId)"
echo "Tenant: $tenant_id"
expected="$(sed -n 's/^entra_tenant_id: "\(.*\)".*/\1/p' "$VARS")"
if [[ -n "$expected" && "$expected" != "$tenant_id" ]]; then
  echo "Wrong tenant: all.yml has $expected. Run: az login --tenant $expected --allow-no-subscriptions" >&2
  exit 1
fi
read -rp "Create or update '$APP_NAME', '$RO_GROUP' and '$RW_GROUP' in this tenant? [y/N] " ok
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

# Print the object ID of a security group, creating it if missing.
ensure_group() {
  local id
  id="$(azq ad group list --filter "displayName eq '$1'" --query '[0].id')"
  [[ -n "$id" ]] || id="$(azq ad group create --display-name "$1" --mail-nickname "$1" --query id)"
  echo "$id"
}
ro_group_id="$(ensure_group "$RO_GROUP")"
rw_group_id="$(ensure_group "$RW_GROUP")"

cat <<EOF

Put these in ansible/inventory/group_vars/all.yml:
entra_tenant_id: "$tenant_id"
entra_client_id: "$client_id"
entra_project_a_ro_group_id: "$ro_group_id"
entra_project_a_rw_group_id: "$rw_group_id"
EOF
