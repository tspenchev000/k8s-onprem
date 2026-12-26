# ACTION=start|restart. Returns when this node answers, so that the next one can be restarted.
set -eu
[ "$ACTION" = restart ] || ! systemctl is-active -q keycloak || ACTION=none
if [ "$ACTION" != none ]; then
  systemctl daemon-reload
  systemctl "$ACTION" keycloak
  echo started
fi
for _ in $(seq 80); do
  curl -fsS -o /dev/null --max-time 5 --resolve "$RESOLVE" "$URL" 2>/dev/null && exit 0
  sleep 3
done
echo "Keycloak does not answer. Look at: journalctl -u keycloak" >&2
exit 1
