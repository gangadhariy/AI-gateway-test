#!/usr/bin/env bash
# exercise-gateway.sh
# Generate traffic through the AI Gateway while changing mock-provider scenarios.
# Linux: bash scripts/exercise-gateway.sh --scenario rate-limit --requests 20 --concurrency 4
# Windows: run from Git Bash or WSL (not native PowerShell).
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

GATEWAY_BASE="${GATEWAY_BASE_URL:-http://localhost:8000}"
PROVIDER_ADMIN="${MOCK_ADMIN_URL:-http://localhost:9000/admin/scenario}"
CHAT_PATH="${CHAT_COMPLETIONS_PATH:-/v1/chat/completions}"
REQUESTS="${TRAFFIC_REQUESTS:-10}"
CONCURRENCY="${TRAFFIC_CONCURRENCY:-2}"
PAUSE="${TRAFFIC_PAUSE_SECONDS:-0}"
BREAKER_COOLDOWN="${BREAKER_COOLDOWN_SECONDS:-16}"
MODEL_NAME="${GATEWAY_MODEL_NAME:-mock-model}"
AUTH_TOKEN="${GATEWAY_API_KEY:-}"
SCENARIO="all"
REPORT_DIR="${TRAFFIC_REPORT_DIR:-reports}"

usage() {
  cat <<'EOF'
Usage:
  bash scripts/exercise-gateway.sh [options]

Options:
  --scenario NAME     all, healthy, rate-limit, server-error, slow, timeout,
                      outage, down, mixed
  --requests N        requests per scenario (default: 10)
  --concurrency N     parallel requests (default: 2)
  --pause SECONDS     delay between request batches (default: 0)
  --gateway URL       gateway base URL (default: http://localhost:8000)
  --provider-admin URL mock provider admin URL
  --help              show this help

Environment overrides:
  GATEWAY_BASE_URL, MOCK_ADMIN_URL, TRAFFIC_REQUESTS, TRAFFIC_CONCURRENCY,
  TRAFFIC_PAUSE_SECONDS, BREAKER_COOLDOWN_SECONDS, GATEWAY_MODEL_NAME, GATEWAY_API_KEY, TRAFFIC_REPORT_DIR

Examples:
  bash scripts/exercise-gateway.sh
  bash scripts/exercise-gateway.sh --scenario rate-limit --requests 20 --concurrency 5
  TRAFFIC_REQUESTS=30 TRAFFIC_CONCURRENCY=6 bash scripts/exercise-gateway.sh --scenario mixed
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --scenario) SCENARIO="${2:?scenario value required}"; shift 2 ;;
    --requests) REQUESTS="${2:?request count required}"; shift 2 ;;
    --concurrency) CONCURRENCY="${2:?concurrency value required}"; shift 2 ;;
    --pause) PAUSE="${2:?pause value required}"; shift 2 ;;
    --gateway) GATEWAY_BASE="${2:?gateway URL required}"; shift 2 ;;
    --provider-admin) PROVIDER_ADMIN="${2:?provider admin URL required}"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 2 ;;
  esac
done

[[ "$REQUESTS" =~ ^[1-9][0-9]*$ ]] || { echo "--requests must be a positive integer"; exit 2; }
[[ "$CONCURRENCY" =~ ^[1-9][0-9]*$ ]] || { echo "--concurrency must be a positive integer"; exit 2; }
[[ "$PAUSE" =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo "--pause must be zero or a positive number"; exit 2; }

command -v curl >/dev/null || { echo "curl is required"; exit 1; }
command -v awk >/dev/null || { echo "awk is required"; exit 1; }
command -v date >/dev/null || { echo "date is required"; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTROL_SCRIPT="$SCRIPT_DIR/control-provider.sh"
[[ -f "$CONTROL_SCRIPT" ]] || { echo "Missing $CONTROL_SCRIPT"; exit 1; }
mkdir -p "$REPORT_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
CSV_REPORT="$REPORT_DIR/gateway-traffic-$STAMP.csv"
SUMMARY_REPORT="$REPORT_DIR/gateway-traffic-$STAMP.txt"
WORK_DIR="$(mktemp -d)"
CURRENT_SCENARIO=""

cleanup() {
  if [[ -n "$CURRENT_SCENARIO" ]]; then
    echo
    echo "Restoring mock provider to healthy..."
    MOCK_ADMIN_URL="$PROVIDER_ADMIN" bash "$CONTROL_SCRIPT" healthy >/dev/null 2>&1 || \
      echo "WARNING: Could not restore provider automatically. Run: bash scripts/control-provider.sh healthy"
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Basic preflight checks. Health endpoint is deliberately not assumed; use the
# chat route for the gateway and admin GET for the provider.
echo "Checking gateway at $GATEWAY_BASE ..."
curl -sS --max-time 5 -o /dev/null "$GATEWAY_BASE/health/live" || {
  echo "Gateway liveness check failed. Start/port-forward the gateway to localhost:8000 first."
  exit 1
}
echo "Checking mock-provider admin API at $PROVIDER_ADMIN ..."
MOCK_ADMIN_URL="$PROVIDER_ADMIN" bash "$CONTROL_SCRIPT" --show >/dev/null

printf 'scenario,request,status,seconds,result\n' > "$CSV_REPORT"
: > "$SUMMARY_REPORT"

set_provider_scenario() {
  local name="$1"
  CURRENT_SCENARIO="$name"
  MOCK_ADMIN_URL="$PROVIDER_ADMIN" bash "$CONTROL_SCRIPT" "$name"
}

send_one() {
  local scenario="$1" index="$2" body_file="$WORK_DIR/body-${scenario}-${index}"
  local output status elapsed token_header=()
  if [[ -n "$AUTH_TOKEN" ]]; then
    token_header=(-H "Authorization: Bearer $AUTH_TOKEN")
  fi
  output="$(curl -sS --max-time 35 -o "$body_file" -w '%{http_code} %{time_total}' \
    -X POST "$GATEWAY_BASE$CHAT_PATH" \
    -H 'Content-Type: application/json' "${token_header[@]}" \
    --data "{\"model\":\"$MODEL_NAME\",\"messages\":[{\"role\":\"user\",\"content\":\"automated gateway reliability check $scenario $index\"}]}" 2>/dev/null)" || output="000 35.000"
  status="${output%% *}"
  elapsed="${output##* }"
  local result="HTTP_ERROR"
  [[ "$status" == "200" ]] && result="OK"
  printf '%s,%s,%s,%s,%s\n' "$scenario" "$index" "$status" "$elapsed" "$result" >> "$CSV_REPORT"
  printf '  %-13s request %-3s -> HTTP %-3s (%ss)\n' "$scenario" "$index" "$status" "$elapsed"
}

run_load() {
  local scenario="$1" next=1 end i
  echo
  echo "=== Scenario: $scenario | requests=$REQUESTS | concurrency=$CONCURRENCY ==="
  set_provider_scenario "$scenario" >/dev/null
  while (( next <= REQUESTS )); do
    end=$((next + CONCURRENCY - 1))
    (( end > REQUESTS )) && end="$REQUESTS"
    local pids=()
    for ((i=next; i<=end; i++)); do
      send_one "$scenario" "$i" &
      pids+=("$!")
    done
    local pid
    for pid in "${pids[@]}"; do wait "$pid"; done
    next=$((end + 1))
    if [[ "$PAUSE" != "0" && "$next" -le "$REQUESTS" ]]; then sleep "$PAUSE"; fi
  done

  awk -F, -v s="$scenario" '
    NR>1 && $1==s {
      count++; codes[$3]++; if ($4>max) max=$4; sum+=$4
    }
    END {
      printf "  Summary: %d requests; ", count
      for (c in codes) printf "HTTP %s=%d ", c, codes[c]
      if (count) printf "; avg=%.3fs max=%.3fs", sum/count, max
      print ""
    }' "$CSV_REPORT" | tee -a "$SUMMARY_REPORT"
  CURRENT_SCENARIO=""
  MOCK_ADMIN_URL="$PROVIDER_ADMIN" bash "$CONTROL_SCRIPT" healthy >/dev/null
  case "$scenario" in
    rate-limit|server-error|timeout|outage|down|mixed)
      echo "  Waiting ${BREAKER_COOLDOWN}s for gateway circuit breakers to recover..."
      sleep "$BREAKER_COOLDOWN"
      ;;
    *) sleep 2 ;;
  esac
}

echo "AI Gateway traffic and failure exercise"
echo "Gateway: $GATEWAY_BASE"
echo "CSV:     $CSV_REPORT"
echo "Summary: $SUMMARY_REPORT"

case "$SCENARIO" in
  all)
    for item in healthy rate-limit server-error slow timeout outage down mixed; do run_load "$item"; done
    ;;
  healthy|rate-limit|server-error|slow|timeout|outage|down|mixed)
    run_load "$SCENARIO"
    ;;
  *)
    echo "Unsupported scenario: $SCENARIO" >&2
    usage
    exit 2
    ;;
esac

{
  echo "AI Gateway traffic test"
  echo "Timestamp: $STAMP"
  echo "Gateway: $GATEWAY_BASE"
  echo "Requests per scenario: $REQUESTS"
  echo "Concurrency: $CONCURRENCY"
  echo "Scenario selection: $SCENARIO"
  echo
  echo "Response totals:"
  awk -F, 'NR>1 {total++; codes[$3]++} END {
    printf "Total requests: %d\n", total
    for (c in codes) printf "HTTP %s: %d\n", c, codes[c]
  }' "$CSV_REPORT"
  echo
  echo "Detailed results: $CSV_REPORT"
} >> "$SUMMARY_REPORT"

echo
echo "Finished."
echo "CSV report:     $CSV_REPORT"
echo "Summary report: $SUMMARY_REPORT"
echo "Provider is being restored to healthy (also attempted on exit)."
