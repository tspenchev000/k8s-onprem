# Set up policies, sign-in methods and first secrets. Can be run again at any time.
# stdin: admin password, root token (empty after the first run), then the cluster's public key.
set -euo pipefail
export VAULT_TOKEN='' HOME=/nonexistent
read -r admin_password
read -r root_token
public_key="$(cat)"

admin_login() {
  printf %s "$admin_password" | vault write -field=token auth/userpass/login/admin password=- 2>/dev/null
}
has() { # auth|secrets|audit path
  local list
  list="$(vault "$1" list -format=json || [[ "$1" == audit ]])" # an empty audit list is an error
  [[ "$list" == *"\"$2/\""* ]]
}

if [[ -n "$root_token" ]]; then
  export VAULT_TOKEN="$root_token"
else
  VAULT_TOKEN="$(admin_login)" || { echo "Can't sign in to Vault as admin" >&2; exit 1; }
fi

has audit file || { vault audit enable file file_path=/var/log/vault/audit.log; echo changed; }
has secrets secret || { vault secrets enable -path=secret -version=2 kv; echo changed; }

# ---------- Administrator, instead of the root token ----------
vault policy write admin - <<'HCL'
path "secret/*"   { capabilities = ["create", "read", "update", "patch", "delete", "list"] }
path "auth/*"     { capabilities = ["create", "read", "update", "delete", "list", "sudo"] }
path "identity/*" { capabilities = ["create", "read", "update", "delete", "list"] }
path "sys/*"      { capabilities = ["create", "read", "update", "delete", "list", "sudo"] }
HCL
has auth userpass || { vault auth enable userpass; echo changed; }
printf %s "$admin_password" | vault write auth/userpass/users/admin password=- token_policies=admin token_ttl=1h token_max_ttl=8h

# ---------- Pods sign in with their Kubernetes token ----------
has auth jwt || { vault auth enable jwt; echo changed; }
printf %s "$public_key" | vault write auth/jwt/config jwt_validation_pubkeys=- bound_issuer="$ISSUER"

for env in $ENVS; do
  # Each installation can read its own secret and nothing else.
  vault policy write "go-$env" - <<HCL
path "secret/data/$env" { capabilities = ["read"] }
HCL
  vault write "auth/jwt/role/go-$env" role_type=jwt user_claim=sub \
    bound_audiences=vault bound_subject="system:serviceaccount:go-$env:goargo" \
    token_policies="go-$env" token_no_default_policy=true token_type=batch token_ttl=1m

  # Example values. cas=0 writes only if there is nothing yet, so your own values stay.
  if out="$(printf '%s-%s' "$env" "$(openssl rand -hex 12)" | vault kv put -cas=0 -mount=secret "$env" "db_user=${env}_user" db_pass=- 2>&1)"; then
    echo "changed: created secret/$env"
  elif [[ "$out" != *check-and-set* ]]; then
    echo "$out" >&2
    exit 1
  fi
done

if [[ -n "$root_token" ]]; then
  # Give up the root token only when the administrator really can sign in.
  [[ -n "$(admin_login)" ]] || { echo "Can't sign in to Vault as admin" >&2; exit 1; }
  vault token revoke -self
  echo "changed: root token revoked"
fi
