#!/usr/bin/env bash
# AI Gateway setup for Ubuntu/Debian.
# Run this script from the cloned repository root:
#   chmod +x Setup-Automation/setup.sh
#   ./Setup-Automation/setup.sh

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CLUSTER_NAME="ai-gateway-cluster"
CONTEXT="kind-${CLUSTER_NAME}"
GATEWAY_IMAGE="gangadhariy/ai-gateway"
GATEWAY_TAG="v1.1.1"
MOCK_IMAGE="gangadhariy/mock-llm"
MOCK_TAG="v3"
CREDENTIALS_FILE="$SCRIPT_DIR/grafana-credentials.txt"

step() { printf '\n\033[1;36m=== %s ===\033[0m\n' "$1"; }
die() { echo "ERROR: $*" >&2; exit 1; }
need_sudo() {
  if [[ "${EUID}" -ne 0 ]] && ! command -v sudo >/dev/null 2>&1; then
    die "sudo is required to install packages."
  fi
}
run_sudo() { if [[ "${EUID}" -eq 0 ]]; then "$@"; else sudo "$@"; fi; }

[[ -f "$PROJECT_ROOT/helm/ai-gateway/Chart.yaml" ]] || die "Gateway Helm chart not found under $PROJECT_ROOT/helm."
[[ -f "$PROJECT_ROOT/helm/mock-llm/Chart.yaml" ]] || die "Mock LLM Helm chart not found under $PROJECT_ROOT/helm."
[[ -f "$PROJECT_ROOT/Monitoring/install-monitoring.sh" ]] || die "Monitoring installer not found: $PROJECT_ROOT/Monitoring/install-monitoring.sh"

step "Checking and installing prerequisites"
need_sudo
if ! command -v curl >/dev/null 2>&1; then run_sudo apt-get update; run_sudo apt-get install -y curl ca-certificates; fi
if ! command -v docker >/dev/null 2>&1; then
  run_sudo apt-get update
  run_sudo apt-get install -y docker.io
fi
if command -v systemctl >/dev/null 2>&1; then run_sudo systemctl enable --now docker; fi
# Check Docker access and configure permissions if required
if ! docker info >/dev/null 2>&1; then
  echo "Docker is installed, but the current user cannot access it."

  if [[ "${EUID}" -eq 0 ]]; then
    die "Docker is not accessible even as root. Check Docker service status."
  fi

  echo "Adding user '$USER' to the Docker group..."
  run_sudo usermod -aG docker "$USER"

  echo "Activating Docker group membership..."
  exec newgrp docker -c "sleep 5; exec bash '$SCRIPT_DIR/setup.sh'"
fi

echo "Waiting 5 seconds for Docker group activation..."
sleep 5

# Verify Docker access
if ! docker info >/dev/null 2>&1; then
  die "Docker access is unavailable. Check Docker service and group permissions."
fi

echo "Docker access successfully verified."

if ! command -v kubectl >/dev/null 2>&1; then
  arch="$(uname -m)"
  case "$arch" in x86_64) karch=amd64;; aarch64|arm64) karch=arm64;; *) die "Unsupported architecture: $arch";; esac
  kver="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
  tmp="$(mktemp)"
  curl -fsSL "https://dl.k8s.io/release/${kver}/bin/linux/${karch}/kubectl" -o "$tmp"
  run_sudo install -m 0755 "$tmp" /usr/local/bin/kubectl
  rm -f "$tmp"
fi
if ! command -v kind >/dev/null 2>&1; then
  arch="$(uname -m)"
  case "$arch" in x86_64) karch=amd64;; aarch64|arm64) karch=arm64;; *) die "Unsupported architecture: $arch";; esac
  tmp="$(mktemp)"
  curl -fsSL "https://kind.sigs.k8s.io/dl/latest/kind-linux-${karch}" -o "$tmp"
  run_sudo install -m 0755 "$tmp" /usr/local/bin/kind
  rm -f "$tmp"
fi
if ! command -v helm >/dev/null 2>&1; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
fi
for tool in curl docker kubectl kind helm; do command -v "$tool" >/dev/null || die "$tool is missing from PATH."; done

step "Creating or reusing kind cluster"
if ! kind get clusters | grep -Fxq "$CLUSTER_NAME"; then
  kind create cluster --name "$CLUSTER_NAME" --wait 180s
else
  echo "kind cluster '$CLUSTER_NAME' already exists; reusing it."
fi
kubectl --context "$CONTEXT" cluster-info

step "Deploying Mock LLM Provider"
helm upgrade --install mock-llm "$PROJECT_ROOT/helm/mock-llm" \
  --kube-context "$CONTEXT" --namespace llm-ns --create-namespace \
  --set "image.repository=${MOCK_IMAGE}" --set "image.tag=${MOCK_TAG}" \
  --wait --timeout 5m

step "Deploying AI Gateway"
PROVIDER_URL="http://mock-llm.llm-ns.svc.cluster.local:9000"
helm upgrade --install ai-gateway "$PROJECT_ROOT/helm/ai-gateway" \
  --kube-context "$CONTEXT" --namespace ai-gateway --create-namespace \
  --set "image.repository=${GATEWAY_IMAGE}" --set "image.tag=${GATEWAY_TAG}" \
  --set "provider.url=${PROVIDER_URL}" \
  --set-string "config.AIGW_LLM_PROVIDER_URL=${PROVIDER_URL}" \
  --wait --timeout 5m

step "Verifying application deployments"
kubectl --context "$CONTEXT" rollout status deployment/mock-llm -n llm-ns --timeout=180s
kubectl --context "$CONTEXT" rollout status deployment/ai-gateway -n ai-gateway --timeout=180s
kubectl --context "$CONTEXT" get pods -n llm-ns
kubectl --context "$CONTEXT" get pods -n ai-gateway

step "Installing Prometheus and Grafana"
bash "$PROJECT_ROOT/Monitoring/install-monitoring.sh" --context "$CONTEXT"

step "Saving Grafana credentials to a separate text file"
password="$(kubectl --context "$CONTEXT" get secret grafana -n default -o jsonpath='{.data.admin-password}' | base64 --decode)"
[[ -n "$password" ]] || die "Could not retrieve the Grafana admin password."
umask 077
mkdir -p "$SCRIPT_DIR"
{
  printf 'Grafana username: admin\n'
  printf 'Grafana password: %s\n' "$password"
} > "$CREDENTIALS_FILE"
chmod 600 "$CREDENTIALS_FILE"
echo "Grafana credentials saved to: $CREDENTIALS_FILE"
echo "File permissions: 600 (owner read/write only)."

step "Setup complete"
cat <<EOF

================ ACCESS INSTRUCTIONS ================

No port-forwarding process has been started or left running by this script.
The setup script does not create background port-forward processes.

1. Grafana credentials:
   cat "$CREDENTIALS_FILE"

2. On an AWS EC2 VM, open a NEW SSH terminal and run these commands
   in the foreground (keep each terminal open):

   AI Gateway:
   kubectl --context $CONTEXT port-forward --address 0.0.0.0 -n ai-gateway svc/ai-gateway 8000:8000

   Grafana:
   kubectl --context $CONTEXT port-forward --address 0.0.0.0 -n default svc/grafana 3000:80

3. Open these URLs from your computer:
   AI Gateway health: http://EC2_PUBLIC_IP:8000/health/ready
   Grafana:           http://EC2_PUBLIC_IP:3000

4. AWS Security Group inbound rules:
   TCP 22   - your public IP/32
   TCP 8000 - your public IP/32
   TCP 3000 - your public IP/32
   Do not expose Prometheus port 9090 publicly.

5. Port-forwarding is foreground, not background:
   Keep the SSH terminals open. Press Ctrl+C to stop each port-forward.
   Closing the SSH session also stops the port-forward.

For a local Linux machine, use the same commands without --address 0.0.0.0
and browse to http://localhost:8000 and http://localhost:3000.
=====================================================
EOF

whatever i modified here just give ps1 file for this (docker group enable not needed )
