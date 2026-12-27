# Send stdin (OTLP as JSON) to the collector in the cluster, the way an app does.
set -euo pipefail
log="$(mktemp)"
kubectl -n monitoring port-forward service/otel-collector :4318 >"$log" 2>&1 &
trap 'kill %1 2>/dev/null; rm -f "$log"' EXIT
for _ in $(seq 20); do
  port="$(sed -n 's/^Forwarding from 127.0.0.1:\([0-9]*\).*/\1/p' "$log")"
  [[ -n "$port" ]] && break
  sleep 0.5
done
[[ -n "$port" ]] || { cat "$log" >&2; exit 1; }
curl -fsS --max-time 10 -H 'Content-Type: application/json' -d @- "http://127.0.0.1:$port/v1/traces"
