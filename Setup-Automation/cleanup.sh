#!/usr/bin/env bash
# FULL AI Gateway environment and tooling cleanup for Ubuntu/Debian.
# Run from the cloned repository root:
#   chmod +x Setup-Automation/cleanup.sh
#   ./Setup-Automation/cleanup.sh
#
# WARNING: This removes Docker and ALL local Docker data, not just this project.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLUSTER_NAME="ai-gateway-cluster"
CREDENTIALS_FILE="$SCRIPT_DIR/grafana-credentials.txt"

step() { printf '\n\033[1;36m=== %s ===\033[0m\n' "$1"; }
die() { echo "ERROR: $*" >&2; exit 1; }

if [[ "${EUID}" -ne 0 ]] && ! command -v sudo >/dev/null 2>&1; then
  die "sudo is required to uninstall system packages and remove Docker data."
fi

run_sudo() {
  if [[ "${EUID}" -eq 0 ]]; then "$@"; else sudo "$@"; fi
}

step "Warning: full Docker and Kubernetes tooling removal"
cat <<EOF
This script will remove:
  - kind cluster: $CLUSTER_NAME, if it exists
  - Docker Engine packages and Docker/containerd data
  - ALL local Docker containers, images, volumes, and networks
  - kind, kubectl, and Helm executables/packages
  - Current user's Docker, Kubernetes, and Helm configuration/cache
  - Generated Grafana credentials file

This affects every Docker/Kubernetes project on this machine.
Project source files and documentation will NOT be deleted.
EOF

printf "\nType 'REMOVE-ALL-DOCKER-KUBERNETES-TOOLS' to continue: "
read -r confirmation
[[ "$confirmation" == "REMOVE-ALL-DOCKER-KUBERNETES-TOOLS" ]] || {
  echo "Confirmation did not match. Cleanup cancelled."
  exit 0
}

step "Deleting the AI Gateway kind cluster"
if command -v kind >/dev/null 2>&1; then
  if kind get clusters 2>/dev/null | grep -Fxq "$CLUSTER_NAME"; then
    kind delete cluster --name "$CLUSTER_NAME" || die "Could not delete kind cluster."
    echo "Deleted kind cluster '$CLUSTER_NAME'."
  else
    echo "kind cluster '$CLUSTER_NAME' does not exist."
  fi
else
  echo "kind is not installed; skipping cluster deletion."
fi

step "Stopping Docker services"
if command -v systemctl >/dev/null 2>&1; then
  run_sudo systemctl stop docker.service docker.socket containerd.service 2>/dev/null || true
  run_sudo systemctl disable docker.service docker.socket containerd.service 2>/dev/null || true
fi

step "Removing Docker packages"
if command -v apt-get >/dev/null 2>&1; then
  run_sudo apt-get purge -y \
    docker.io docker-doc docker-compose docker-compose-v2 docker-buildx \
    docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
    podman-docker containerd runc 2>/dev/null || true
  run_sudo apt-get autoremove -y --purge
  run_sudo apt-get autoclean
else
  echo "apt-get not found. Docker package removal was skipped; remove Docker using this OS's package manager."
fi

step "Removing kind, kubectl, and Helm executables/packages"
for binary in kind kubectl helm; do
  binary_path="$(command -v "$binary" 2>/dev/null || true)"
  if [[ -n "$binary_path" ]]; then
    echo "Removing $binary at $binary_path"
    run_sudo rm -f -- "$binary_path"
  fi
done

if command -v apt-get >/dev/null 2>&1; then
  run_sudo apt-get purge -y kubectl kind helm 2>/dev/null || true
  run_sudo apt-get autoremove -y --purge
fi

step "Removing Docker and containerd data"
# This permanently deletes all local Docker images, containers, volumes, and state.
run_sudo rm -rf \
  /var/lib/docker \
  /var/lib/containerd \
  /etc/docker \
  /etc/containerd \
  /run/docker \
  /run/containerd \
  /var/run/docker.sock

step "Removing current user's Docker, Kubernetes, and Helm files"
rm -rf \
  "$HOME/.docker" \
  "$HOME/.kube" \
  "$HOME/.config/helm" \
  "$HOME/.cache/helm" \
  "$HOME/.local/share/helm"

step "Removing Grafana credentials"
if [[ -f "$CREDENTIALS_FILE" ]]; then
  rm -f -- "$CREDENTIALS_FILE"
  echo "Removed: $CREDENTIALS_FILE"
else
  echo "Grafana credentials file does not exist."
fi

step "Full cleanup complete"
cat <<EOF

================ CLEANUP SUMMARY ================

Removed where installed:
  - AI Gateway kind cluster
  - Docker Engine packages and Docker/containerd data
  - All local Docker containers, images, volumes, and networks
  - kind, kubectl, and Helm
  - Current user's Docker/Kubernetes/Helm configuration and caches
  - Generated Grafana credentials file

Not removed:
  - Project source code and documentation
  - Other unrelated system packages

A reboot is recommended if Docker-related processes or services remain.

=================================================

EOF
