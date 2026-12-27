#!/usr/bin/env bash
# Usage: otel-client-cert.sh DIR   Certificate with which the collector in the cluster signs in to Tempo.
# It is self-signed: Tempo trusts exactly this one, so no CA is needed.
set -euo pipefail
umask 077
cd "$1"
[[ -s otel-client.crt && -s otel-client.key ]] && exit 0
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 -subj "/CN=otel-collector" \
  -addext extendedKeyUsage=clientAuth -keyout otel-client.key -out otel-client.crt 2>/dev/null
echo created
