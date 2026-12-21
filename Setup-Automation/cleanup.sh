#!/usr/bin/env bash
# AI Gateway environment cleanup for Ubuntu/Linux.
# Run this script from the cloned repository root:
#   chmod +x Setup-Automation/cleanup.sh
#   ./Setup-Automation/cleanup.sh

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLUSTER_NAME="ai-gateway-cluster"
CONTEXT="kind-${CLUSTER_NAME}"
CREDENTIALS_FILE="$SCRIPT_DIR/grafana-credentials.txt"

step() {
  printf '\n\033[1;36m=== %s ===\033[0m\n' "$1"
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

step "Checking cleanup prerequisites"

command -v kind >/dev/null 2>&1 || die "kind is not installed or is not available in PATH."

step "Checking kind cluster"

if ! kind get clusters | grep -Fxq "$CLUSTER_NAME"; then
  echo "kind cluster '$CLUSTER_NAME' does not exist."
else
  cat <<EOF
The following environment will be deleted:
  Cluster:       $CLUSTER_NAME
  Context:       $CONTEXT
  Namespaces and all resources inside the cluster
  Helm releases, deployments, services, secrets, and monitoring resources

This operation cannot be undone.
EOF

  printf "\nType '%s' to confirm complete cleanup: " "$CLUSTER_NAME"
  read -r confirmation

  if [[ "$confirmation" != "$CLUSTER_NAME" ]]; then
    echo "Confirmation did not match. Cleanup cancelled."
    exit 0
  fi

  step "Deleting kind cluster"

  kind delete cluster --name "$CLUSTER_NAME" ||
    die "Failed to delete kind cluster '$CLUSTER_NAME'."

  echo "kind cluster '$CLUSTER_NAME' deleted successfully."
fi

step "Removing Grafana credentials file"

if [[ -f "$CREDENTIALS_FILE" ]]; then
  rm -f -- "$CREDENTIALS_FILE"
  echo "Removed: $CREDENTIALS_FILE"
else
  echo "Grafana credentials file does not exist. Nothing to remove."
fi

step "Cleanup complete"

cat <<EOF

================ CLEANUP SUMMARY ================

The AI Gateway Kubernetes environment has been removed.

Removed:
  - kind cluster: $CLUSTER_NAME
  - AI Gateway and Mock LLM Kubernetes resources
  - Prometheus and Grafana Kubernetes resources
  - Kubernetes namespaces and Helm releases in this cluster
  - Grafana credentials file, if it existed

Not removed:
  - Docker Engine
  - Docker images stored locally
  - kubectl, kind, and Helm executables
  - Project source files and documentation

Any port-forward sessions connected to the deleted cluster will stop working.

=================================================

EOF
