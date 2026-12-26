#!/usr/bin/env bash
# Usage: pki.sh DIR IP...   Internal CA and one certificate per node, for etcd and PostgreSQL.
# The public wildcard certificate can't be used: it isn't valid for clients or for IP addresses.
set -euo pipefail
umask 077
dir="$1"
shift
mkdir -p "$dir"
cd "$dir"

if [[ ! -s ca.key || ! -s ca.crt ]]; then
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 -subj "/CN=k8s-onprem internal CA" \
    -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign -keyout ca.key -out ca.crt 2>/dev/null
  rm -f ./*.*.*.*.crt
  echo "created CA"
fi
for ip in "$@"; do
  [[ -s "$ip.crt" && -s "$ip.key" ]] && continue
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=$ip" -keyout "$ip.key" -out "$ip.csr" 2>/dev/null
  openssl x509 -req -in "$ip.csr" -CA ca.crt -CAkey ca.key -CAcreateserial -days 3650 -out "$ip.crt" 2>/dev/null \
    -extfile <(printf 'subjectAltName=IP:%s\nextendedKeyUsage=serverAuth,clientAuth\nbasicConstraints=CA:FALSE\n' "$ip")
  rm "$ip.csr"
  echo "created $ip"
done
