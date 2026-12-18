#!/usr/bin/env bash
# control-provider.sh
# Configure the AI Gateway project's mock provider through its admin API.
# Linux: bash scripts/control-provider.sh rate-limit
# Windows: run from Git Bash or WSL (not native PowerShell).
set -Eeuo pipefail

ADMIN_URL="${MOCK_ADMIN_URL:-http://localhost:9000/admin/scenario}"
CURL_TIMEOUT="${ADMIN_TIMEOUT_SECONDS:-8}"

usage() {
  cat <<'EOF'
Usage:
  bash scripts/control-provider.sh [--url URL] [--show]
  bash scripts/control-provider.sh [--url URL] <scenario>
  bash scripts/control-provider.sh [--url URL] custom '<json>'

Scenarios:
  healthy       Provider responds normally
  rate-limit    Provider returns HTTP 429 for every request
  server-error  Provider returns HTTP 500 for every request
  slow          Provider adds 2.5 seconds of latency
  timeout       Provider adds 15 seconds of latency (gateway may time out)
  outage        Provider temporarily returns unavailable responses (60 seconds)
  down          Provider stays unavailable until changed
  mixed         Combination of rate limits, server errors and latency

Environment:
  MOCK_ADMIN_URL=http://localhost:9000/admin/scenario
EOF
}

request() {
  local method="$1" data="${2:-}" tmp code
  tmp="$(mktemp)"
  if [[ "$method" == "GET" ]]; then
    if ! code="$(curl -sS --max-time "$CURL_TIMEOUT" -o "$tmp" -w '%{http_code}' "$ADMIN_URL")"; then
      echo "ERROR: Cannot reach mock-provider admin API: $ADMIN_URL" >&2
      rm -f "$tmp"; return 1
    fi
  else
    if ! code="$(curl -sS --max-time "$CURL_TIMEOUT" -o "$tmp" -w '%{http_code}' \
      -X POST "$ADMIN_URL" -H 'Content-Type: application/json' --data "$data")"; then
      echo "ERROR: Cannot reach mock-provider admin API: $ADMIN_URL" >&2
      rm -f "$tmp"; return 1
    fi
  fi
  cat "$tmp"
  echo
  rm -f "$tmp"
  [[ "$code" =~ ^2 ]] || { echo "ERROR: Provider admin API returned HTTP $code" >&2; return 1; }
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then usage; exit 0; fi
if [[ "${1:-}" == "--url" ]]; then
  [[ $# -ge 2 ]] || { usage; exit 2; }
  ADMIN_URL="$2"; shift 2
fi
if [[ $# -eq 0 || "${1:-}" == "--show" ]]; then
  echo "Current mock-provider configuration:"
  request GET
  exit
fi

scenario="$1"; shift
case "$scenario" in
  healthy)      payload='{"preset":"healthy"}' ;;
  rate-limit)   payload='{"rate_limit_rate":1.0,"retry_after_seconds":1}' ;;
  server-error) payload='{"failure_rate":1.0}' ;;
  slow)         payload='{"base_latency_ms":2500,"extra_latency_ms":0,"latency_jitter_ms":500}' ;;
  timeout)      payload='{"base_latency_ms":15000,"extra_latency_ms":0,"latency_jitter_ms":0}' ;;
  outage)       payload='{"unavailable_seconds":60}' ;;
  down)         payload='{"preset":"down"}' ;;
  mixed)        payload='{"rate_limit_rate":0.25,"failure_rate":0.25,"base_latency_ms":1000,"extra_latency_ms":1500,"latency_jitter_ms":750,"retry_after_seconds":1}' ;;
  custom)
    [[ $# -ge 1 ]] || { echo "custom requires a JSON object"; usage; exit 2; }
    payload="$1"
    ;;
  *)
    echo "Unknown scenario: $scenario" >&2
    usage
    exit 2
    ;;
esac

echo "Applying scenario '$scenario' to $ADMIN_URL"
request POST "$payload"
