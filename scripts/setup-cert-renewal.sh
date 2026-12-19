#!/usr/bin/env bash
# One-time setup of automatic certificate renewal on the automation host.
# Run as the 'ansible' user, after creating ~/.k8s-acme.env (see acme.env.example).
set -euo pipefail

LEGO_VERSION=5.10.3
LEGO_SHA256=7cc659e72831edb002a772269b8c23eddb258f620ab2b3406bda52ea3223aa24
repo="$(cd "$(dirname "$0")/.." && pwd)"

[[ "$EUID" -ne 0 ]] || { echo "Run as the ansible user, not root" >&2; exit 1; }
[[ -r "$HOME/.k8s-acme.env" ]] || { echo "Create ~/.k8s-acme.env first, see scripts/acme.env.example" >&2; exit 1; }
chmod 600 "$HOME/.k8s-acme.env"

if ! lego --version 2>/dev/null | grep -qF "$LEGO_VERSION"; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/lego.tar.gz" \
    "https://github.com/go-acme/lego/releases/download/v${LEGO_VERSION}/lego_v${LEGO_VERSION}_linux_amd64.tar.gz"
  echo "$LEGO_SHA256  $tmp/lego.tar.gz" | sha256sum -c -
  tar -xzf "$tmp/lego.tar.gz" -C "$tmp" lego
  sudo install -m 755 "$tmp/lego" /usr/local/bin/lego
fi

# First certificate now, so that problems show up here and not in the timer.
bash "$repo/scripts/renew-cert.sh"

sudo tee /etc/systemd/system/k8s-cert-renew.service >/dev/null <<EOF
[Unit]
Description=Renew the public Kubernetes API certificate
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
Description=Daily check of the public Kubernetes API certificate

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
