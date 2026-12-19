
#!/usr/bin/env bash

# cleanup-monitoring.sh
# Removes Prometheus and Grafana installed through Helm.
# Does not remove the AI Gateway or mock LLM.

set -euo pipefail

echo "=== Monitoring Cleanup ==="

for tool in helm kubectl; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "ERROR: $tool is not installed."
        exit 1
    fi
done

kubectl cluster-info

echo ""
echo "The following Helm releases will be removed:"
helm list -n default

read -r -p "Type YES to uninstall Prometheus and Grafana: " confirmation

if [[ "$confirmation" != "YES" ]]; then
    echo "Cleanup cancelled."
    exit 0
fi

# Uninstall Prometheus
echo "Removing Prometheus..."
helm uninstall prometheus -n default --ignore-not-found

# Uninstall Grafana
echo "Removing Grafana..."
helm uninstall grafana -n default --ignore-not-found

# Remove generated monitoring configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="$SCRIPT_DIR/config"

if [[ -d "$CONFIG_DIR" ]]; then
    rm -rf -- "$CONFIG_DIR"
    echo "Removed generated monitoring configuration."
fi

# Verify cleanup
echo ""
echo "=== Remaining Helm Releases ==="
helm list -n default

echo ""
echo "=== Remaining Pods ==="
kubectl get pods -n default

echo ""
echo "Monitoring cleanup completed!"
echo "AI Gateway and mock LLM resources were not intentionally modified."
