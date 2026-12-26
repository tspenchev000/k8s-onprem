# Unseal the local Vault node. Reads the unseal keys from stdin, one per line.
set -euo pipefail
mapfile -t keys
api() { curl -sS --max-time 10 --resolve "$RESOLVE" "$@"; }

for _ in $(seq 40); do
  status="$(api "$API/seal-status" 2>&1)" || { sleep 3; continue; }
  if [[ "$status" == *'"sealed":false'* ]]; then
    # Unsealed isn't enough: the node must also know the active node.
    [[ "$(api "$API/leader" || true)" =~ \"leader_address\":\"https ]] && exit 0
  else
    # A new node refuses the keys until it has reached the others, so try again.
    for key in "${keys[@]}"; do
      printf '{"key":"%s"}' "$key" | api -o /dev/null -X PUT -d @- "$API/unseal" || true
    done
    echo unsealed
  fi
  sleep 3
done
echo "Vault didn't become ready: $status. Look at: journalctl -u vault" >&2
exit 1
