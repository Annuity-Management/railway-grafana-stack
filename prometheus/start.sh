#!/bin/sh
# Writes the Prometheus configuration from service variables, then starts Prometheus.
#
# This repository is public, so no secret goes into it. The backend metrics key, secret and
# organization id come from service variables. They are written to files at start, and the
# configuration names only those files.
#
# Variables:
#   PROMETHEUS_ENVIRONMENT_LABEL  Value of the "environment" label. Defaults to RAILWAY_ENVIRONMENT_NAME.
#   SCRAPE_BACKEND_TARGET         host:port of the backend, for example assethub-backend.railway.internal:3000.
#   METRICS_API_KEY               Sent as x-api-key to the backend. Required with SCRAPE_BACKEND_TARGET.
#   METRICS_API_SECRET            Sent as x-api-secret to the backend. Required with SCRAPE_BACKEND_TARGET.
#   METRICS_ORGANIZATION_ID       Sent as x-organization-id to the backend. Required with SCRAPE_BACKEND_TARGET.
#   SCRAPE_DB_LISTENER_TARGET     host:port of the db-listener, for example db-listener.railway.internal:3001.
#
# Without SCRAPE_* variables, Prometheus scrapes only itself.
set -eu

config_dir=/tmp/prometheus
secret_dir="$config_dir/secrets"
config="$config_dir/prom.yml"

fail() {
  echo "start.sh: $*" >&2
  exit 1
}

# Values go into YAML inside double quotes, so only plain host, port and label characters are allowed.
check_plain() {
  case "$2" in
    '' | *[!A-Za-z0-9.:_-]*) fail "$1 must not be empty and may contain only letters, digits, '.', ':', '_' and '-'" ;;
  esac
}

write_secret() {
  eval "value=\${$1:-}"
  [ -n "$value" ] || fail "$1 is required when SCRAPE_BACKEND_TARGET is set"
  printf '%s' "$value" > "$secret_dir/$2"
}

environment_label="${PROMETHEUS_ENVIRONMENT_LABEL:-${RAILWAY_ENVIRONMENT_NAME:-local}}"
check_plain PROMETHEUS_ENVIRONMENT_LABEL "$environment_label"

umask 077
mkdir -p "$secret_dir"
rm -f "$secret_dir"/*

cat > "$config" <<EOF
global:
  scrape_interval: 15s
  evaluation_interval: 15s

scrape_configs:
  - job_name: "prometheus"
    static_configs:
      - targets: ["localhost:9090"]
        labels:
          app: "prometheus"
          environment: "$environment_label"
EOF

if [ -n "${SCRAPE_BACKEND_TARGET:-}" ]; then
  check_plain SCRAPE_BACKEND_TARGET "$SCRAPE_BACKEND_TARGET"
  write_secret METRICS_API_KEY api-key
  write_secret METRICS_API_SECRET api-secret
  write_secret METRICS_ORGANIZATION_ID organization-id
  cat >> "$config" <<EOF

  - job_name: "ah-backend"
    scrape_interval: 30s
    static_configs:
      - targets: ["$SCRAPE_BACKEND_TARGET"]
        labels:
          app: "assethub-backend"
          environment: "$environment_label"
    http_headers:
      x-api-key:
        files: ["$secret_dir/api-key"]
      x-api-secret:
        files: ["$secret_dir/api-secret"]
      x-organization-id:
        files: ["$secret_dir/organization-id"]
EOF
fi

if [ -n "${SCRAPE_DB_LISTENER_TARGET:-}" ]; then
  check_plain SCRAPE_DB_LISTENER_TARGET "$SCRAPE_DB_LISTENER_TARGET"
  cat >> "$config" <<EOF

  - job_name: "ah-db-listener"
    scrape_interval: 30s
    static_configs:
      - targets: ["$SCRAPE_DB_LISTENER_TARGET"]
        labels:
          app: "assethub-db-listener"
          environment: "$environment_label"
EOF
fi

exec /bin/prometheus --config.file="$config" --storage.tsdb.path=/prometheus "$@"
