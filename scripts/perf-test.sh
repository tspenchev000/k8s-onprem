#!/usr/bin/env bash
# Sends many requests to every page of the Go app and prints the response times.
# The requests have the user agent "perf-test", to find them in Tempo.
#   bash scripts/perf-test.sh                                # 1000 per page, to dev
#   bash scripts/perf-test.sh https://go-uat.zone21.zoroto.net
#   REQUESTS=200 PARALLEL=5 PAGES="/ /about" bash scripts/perf-test.sh
set -euo pipefail

URL="${1:-https://go-dev.zone21.zoroto.net}"
URL="${URL%/}"
REQUESTS="${REQUESTS:-1000}"   # per page
PARALLEL="${PARALLEL:-20}"     # at the same time, per page
PAGES="${PAGES:-/ /about /notes /status /secrets}"

[[ "$REQUESTS" =~ ^[1-9][0-9]*$ && "$PARALLEL" =~ ^[1-9][0-9]*$ ]] \
  || { echo "REQUESTS and PARALLEL must be whole numbers from 1." >&2; exit 1; }

curl --silent --show-error --max-time 10 --output /dev/null "$URL/readyz" \
  || { echo "$URL doesn't answer." >&2; exit 1; }

dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
read -ra pages <<< "$PAGES"

echo "$REQUESTS requests to each of ${#pages[@]} pages of $URL, $PARALLEL at a time per page"
start=$SECONDS
for i in "${!pages[@]}"; do
  # The counter is behind a #, which curl doesn't send: all requests have the same address.
  # A failed request has code 000 and is counted below, so curl's own result doesn't matter.
  curl --silent --parallel --parallel-max "$PARALLEL" --max-time 30 --user-agent perf-test \
    --output /dev/null --write-out '%{http_code} %{time_total}\n' \
    "$URL${pages[$i]}#[1-$REQUESTS]" > "$dir/$i" || true &
done
wait
echo "Finished in $((SECONDS - start)) s. Times in ms:"

printf '%-12s %8s %8s %8s %8s %8s %8s %8s\n' page requests failed min p50 p95 p99 max
for i in "${!pages[@]}"; do
  LC_ALL=C sort -k2,2n "$dir/$i" | LC_ALL=C awk -v page="${pages[$i]}" '
    # The smallest time that is not below p percent of the requests.
    function pct(p,  n) { n = int(NR * p / 100); if (n < NR * p / 100) n++; return t[n] }
    { t[NR] = $2 * 1000; if ($1 !~ /^[23]/) failed++ }
    END {
      if (!NR) { printf "%-12s no answers\n", page; exit }
      printf "%-12s %8d %8d %8.0f %8.0f %8.0f %8.0f %8.0f\n", page, NR, failed, t[1], pct(50), pct(95), pct(99), t[NR]
    }'
done
