#!/usr/bin/env bash
# One-time setup of a daily timer on the automation host. It copies the wildcard certificate from
# ~/k8s-api-tls to the servers, so a renewed certificate only has to be put there.
# Run as the 'ansible' user, after the cluster is built.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"

[[ "$EUID" -ne 0 ]] || { echo "Run as the ansible user, not root" >&2; exit 1; }

# Once now, so that problems show up here and not in the timer.
bash "$repo/scripts/renew-cert.sh"

sudo tee /etc/systemd/system/k8s-cert-renew.service >/dev/null <<EOF
[Unit]
Description=Copy the wildcard certificate to the Kubernetes and sign-in servers
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
User=$USER
ExecStart=/usr/bin/env bash $repo/scripts/renew-cert.sh
TimeoutStartSec=30min
EOF
sudo tee /etc/systemd/system/k8s-cert-renew.timer >/dev/null <<EOF
[Unit]
Description=Daily copy of the wildcard certificate

[Timer]
OnCalendar=daily
RandomizedDelaySec=4h
Persistent=true

[Install]
WantedBy=timers.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now k8s-cert-renew.timer
systemctl list-timers k8s-cert-renew.timer --no-pager
