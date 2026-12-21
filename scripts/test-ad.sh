#!/usr/bin/env bash
# Sign the test users in through Keycloak, as a browser would, and check their access.
# --offline: first cut the cluster, AD and Keycloak off from the internet and restart the
#            services involved. Access is restored at the end.
set -euo pipefail
cd "$(dirname "$0")/.."

offline=false
case "${1:-}" in
  "") ;;
  --offline) offline=true ;;
  *) echo "Usage: $0 [--offline]" >&2; exit 1 ;;
esac

secrets="$HOME/.k8s-ad"
conf="$PWD/kubeconfig/ad-user.conf"
[[ -r "$conf" ]] || { echo "Run deploy.sh ad first" >&2; exit 1; }
password="$(cat "$secrets/test-users.password")-1"
issuer="$(sed -n 's/.*--oidc-issuer-url=//p' "$conf")"
client="$(sed -n 's/.*--oidc-client-id=//p' "$conf")"
keycloak_ip="$(sed -n '/^\[keycloak\]/,/^$/s/.*ansible_host=//p' ansible/inventory/ad-hosts.ini)"
hostport="${issuer#https://}"
hostport="${hostport%%/*}"
redirect=http://localhost:8000

tmp="$(mktemp -d)"
set_offline() {
  (cd ansible && ansible-playbook -i inventory/hosts.ini -i inventory/ad-hosts.ini -e "offline=$1" offline.yml)
}
cleanup() {
  rm -rf "$tmp"
  if $offline; then
    set_offline false >/dev/null || echo "Could not restore internet access everywhere; the nodes do it themselves within 20 minutes." >&2
  fi
}
trap cleanup EXIT

kc_curl() { curl -sS --max-time 30 --resolve "$hostport:$keycloak_ip" "$@"; }

# Prints an ID token, or nothing if the sign-in is refused.
sign_in() { # user password
  local jar="$tmp/$1.jar" verifier challenge page action code
  verifier="$(openssl rand -hex 32)"
  challenge="$(printf %s "$verifier" | openssl dgst -sha256 -binary | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
  page="$(kc_curl -f -c "$jar" -G "$issuer/protocol/openid-connect/auth" \
    -d response_type=code -d "client_id=$client" -d scope=openid+profile -d state=x \
    --data-urlencode "redirect_uri=$redirect" -d code_challenge_method=S256 -d "code_challenge=$challenge")"
  action="$(grep -o 'action="[^"]*"' <<<"$page" | head -1 | cut -d'"' -f2 | sed 's/&amp;/\&/g')"
  [[ -n "$action" ]] || { echo "No sign-in form from Keycloak" >&2; return 1; }
  code="$(printf %s "$2" | kc_curl -o /dev/null -w '%{redirect_url}' -b "$jar" -c "$jar" "$action" \
    --data-urlencode "username=$1" --data-urlencode "password@-" | sed -n 's/.*[?&]code=\([^&]*\).*/\1/p')"
  [[ -n "$code" ]] || return 0
  kc_curl -f "$issuer/protocol/openid-connect/token" -d grant_type=authorization_code -d "client_id=$client" \
    -d "code=$code" -d "code_verifier=$verifier" --data-urlencode "redirect_uri=$redirect" | jq -r .id_token
}

# The user kubeconfig without its sign-in plugin: the script passes the token instead.
kubectl config view --kubeconfig "$conf" --raw -o json | jq 'del(.users, .contexts[].context.user)' > "$tmp/api.conf"

failed=0
check() { # description expected actual
  if [[ "$2" == "$3" ]]; then echo "  ok    $1: $3"; else echo "  FAIL  $1: $3 (expected $2)"; failed=1; fi
}
can_i() { # token args...
  local token="$1" answer
  shift
  answer="$(kubectl --kubeconfig "$tmp/api.conf" --token "$token" auth can-i "$@" 2>&1)" || true
  echo "${answer##*$'\n'}"
}

if $offline; then
  echo "Blocking internet access and restarting AD, Keycloak and the API servers..."
  set_offline true > "$tmp/offline.log" || { cat "$tmp/offline.log"; exit 1; }
  echo "Waiting for Keycloak..."
  for _ in $(seq 60); do
    kc_curl -f -o /dev/null "$issuer/.well-known/openid-configuration" 2>/dev/null && break
    sleep 3
  done
fi

# user, then expected answers: list pods, create deployments, read Secrets, list pods elsewhere
while read -r user pods deploy secrets_ok other; do
  echo "$user"
  token="$(sign_in "$user" "$password")"
  [[ -n "$token" ]] || { echo "  FAIL  sign-in refused"; failed=1; continue; }

  # After a restart the API servers need a moment to fetch Keycloak's keys.
  for _ in $(seq 20); do
    name="$(kubectl --kubeconfig "$tmp/api.conf" --token "$token" auth whoami -o jsonpath='{.status.userInfo.username}' 2>&1)" && break
    sleep 3
  done
  check "Kubernetes sees" "ad:$user" "$name"
  check "list pods in project-a" "$pods" "$(can_i "$token" list pods -n project-a)"
  check "create deployments in project-a" "$deploy" "$(can_i "$token" create deployments.apps -n project-a)"
  check "read Secrets in project-a" "$secrets_ok" "$(can_i "$token" get secrets -n project-a)"
  check "list pods in kube-system" "$other" "$(can_i "$token" list pods -n kube-system)"
done <<'USERS'
alice yes no no no
bob yes yes yes no
carol no no no no
dave yes no no no
USERS

domain="${hostport%%:*}"
domain="${domain#*.}"
echo "alice@$domain"
check "sign-in with the full name" accepted "$([[ -n "$(sign_in "alice@$domain" "$password")" ]] && echo accepted || echo refused)"

echo "wrong password"
check "sign-in" refused "$([[ -z "$(sign_in alice "wrong-$password")" ]] && echo refused || echo accepted)"

echo
if ((failed)); then echo "Some checks failed."; exit 1; fi
if $offline; then echo "All checks passed without internet access."; else echo "All checks passed."; fi
