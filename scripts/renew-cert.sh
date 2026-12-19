#!/usr/bin/env bash
# Get or renew the public API certificate and copy it to the masters.
# Run daily by the k8s-cert-renew timer. Does nothing on most days.
set -euo pipefail
cd "$(dirname "$0")/.."

ENV_FILE="${ENV_FILE:-$HOME/.k8s-acme.env}"
[[ -r "$ENV_FILE" ]] || { echo "Missing $ENV_FILE, see scripts/acme.env.example" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"
: "${LEGO_EMAIL:?set it in $ENV_FILE}" "${LEGO_DNS:?set it in $ENV_FILE}"

host="$(sed -n 's/^api_public_host: *\([^ ]*\).*/\1/p' ansible/inventory/group_vars/all.yml)"
tls_dir="$HOME/k8s-api-tls" # api_tls_cert / api_tls_key in group_vars/all.yml
export LEGO_PATH="${LEGO_PATH:-$HOME/.lego}"
umask 077

# Renews only when about a third of the lifetime is left.
lego run --accept-tos --domains "$host"

mkdir -p "$tls_dir"
install -m 600 "$LEGO_PATH/certificates/$host.crt" "$tls_dir/fullchain.pem"
install -m 600 "$LEGO_PATH/certificates/$host.key" "$tls_dir/privkey.pem"

# Every time, so that a copy that failed yesterday is repaired today.
cd ansible
ansible-playbook cert.yml
