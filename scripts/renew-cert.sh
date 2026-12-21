#!/usr/bin/env bash
# Copy the wildcard certificate from ~/k8s-api-tls to all servers that use it.
# Run daily by the k8s-cert-renew timer. It doesn't issue certificates: replace the files yourself.
set -euo pipefail
exec bash "$(dirname "$0")/deploy.sh" cert
