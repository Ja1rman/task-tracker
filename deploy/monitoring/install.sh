#!/usr/bin/env bash
set -euo pipefail
umask 077
# shellcheck source=scripts/cluster-common.sh
source "$(dirname "$0")/../../scripts/cluster-common.sh"
here="$repo/deploy/monitoring"

select_cluster
kube get namespace potok >/dev/null
kube apply -f - < "$here/namespace.yaml"

secret=$(kube -n monitoring get secret grafana-admin --ignore-not-found -o name)
if [[ -z $secret ]]; then
  create_password_secret monitoring grafana-admin 24
fi

kubectl kustomize "$here" | kube apply -f -
for workload in daemonset/node-exporter deployment/kube-state-metrics deployment/prometheus deployment/grafana; do
  kube -n monitoring rollout status "$workload" --timeout=300s
done
