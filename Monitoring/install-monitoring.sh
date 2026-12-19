
#!/usr/bin/env bash

# install-monitoring.sh
# Installs Prometheus and Grafana using Helm.
# Configures Prometheus to scrape AI Gateway metrics.
# Configures Prometheus as Grafana's default data source.

set -euo pipefail

echo "=== AI Gateway Monitoring Installation ==="

# Check required tools
for tool in helm kubectl; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "ERROR: $tool is not installed or not in PATH."
        exit 1
    fi
done

# Verify Kubernetes connection
kubectl cluster-info

# Verify AI Gateway service
kubectl get service ai-gateway -n ai-gateway

# Create configuration directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="$SCRIPT_DIR/config"

mkdir -p "$CONFIG_DIR"

# Prometheus scrape configuration
cat > "$CONFIG_DIR/prometheus-scrape.yaml" <<'EOF'
extraScrapeConfigs: |
  - job_name: "ai-gateway"
    scrape_interval: 15s
    metrics_path: /metrics
    static_configs:
      - targets:
          - "ai-gateway.ai-gateway.svc.cluster.local:8000"
EOF

# Grafana data source configuration
cat > "$CONFIG_DIR/grafana-datasource.yaml" <<'EOF'
datasources:
  datasources.yaml:
    apiVersion: 1
    datasources:
      - name: Prometheus
        type: prometheus
        access: proxy
        url: http://prometheus-server.default.svc.cluster.local
        isDefault: true
EOF

# Add Helm repositories
echo "Adding Helm repositories..."

helm repo add prometheus-community \
    https://prometheus-community.github.io/helm-charts \
    --force-update

helm repo add grafana \
    https://grafana.github.io/helm-charts \
    --force-update

helm repo update

# Install or upgrade Prometheus
echo "Installing Prometheus..."

helm upgrade --install prometheus prometheus-community/prometheus \
    --namespace default \
    --create-namespace \
    --values "$CONFIG_DIR/prometheus-scrape.yaml" \
    --wait \
    --timeout 5m

# Install or upgrade Grafana
echo "Installing Grafana..."

helm upgrade --install grafana grafana/grafana \
    --namespace default \
    --values "$CONFIG_DIR/grafana-datasource.yaml" \
    --wait \
    --timeout 5m

# Display installation status
echo "=== Monitoring Pods ==="
kubectl get pods -n default

echo "=== Monitoring Services ==="
kubectl get services -n default

echo "=== Helm Releases ==="
helm list -n default

# Retrieve Grafana admin password
echo "=== Grafana Credentials ==="

SECRET=$(kubectl get secret grafana -n default \
    -o jsonpath='{.data.admin-password}')

PASSWORD=$(printf '%s' "$SECRET" | base64 --decode)

echo "Username: admin"
echo "Password: $PASSWORD"

# Access instructions
echo "=== Access Instructions ==="

echo "Prometheus: http://localhost:9090"
echo "Grafana:    http://localhost:3000"

echo "Run these commands in separate terminals:"
echo "kubectl port-forward -n default service/prometheus-server 9090:80"
echo "kubectl port-forward -n default service/grafana 3000:80"

echo "Installation and configuration completed!"
