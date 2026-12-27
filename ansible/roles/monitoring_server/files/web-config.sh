# Write the web config of Prometheus: HTTPS, and the users with their password hashes.
# stdin: one "name password" per line. The hashes are salted, so they are made again only
# when a password no longer matches.
set -euo pipefail
hashes=/etc/prometheus/users.htpasswd
touch "$hashes"
chmod 600 "$hashes"
while read -r name password; do
  [[ -n "$name" ]] || continue # Ansible ends stdin with an empty line
  printf %s "$password" | htpasswd -vi "$hashes" "$name" >/dev/null 2>&1 && continue
  printf %s "$password" | htpasswd -iB -C 10 "$hashes" "$name" 2>/dev/null
  echo "changed: $name"
done
new="$(mktemp)"
trap 'rm -f "$new"' EXIT
{
  echo "tls_server_config:"
  echo "  cert_file: /etc/prometheus/tls/tls.crt"
  echo "  key_file: /etc/prometheus/tls/tls.key"
  echo "basic_auth_users:"
  sed 's/^\([^:]*\):\(.*\)$/  \1: "\2"/' "$hashes"
} >"$new"
promtool check web-config "$new" >/dev/null
cmp -s "$new" /etc/prometheus/web.yml || { install -o root -g prometheus -m 0640 "$new" /etc/prometheus/web.yml; echo changed; }
