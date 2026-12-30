#!/usr/bin/env bash
# Открывает только локальные порты существующего тестового кластера проекта.
set -euo pipefail
export POTOK_PROFILE=kind
# shellcheck source=scripts/cluster-common.sh
source "$(dirname "$0")/cluster-common.sh"
select_cluster
pids=()
close_ports() {
  trap - EXIT INT TERM
  local pid
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  wait || true
}
trap close_ports EXIT
trap 'exit 0' INT TERM
for spec in potok/frontend/8080:8080 monitoring/grafana/3001:3000 monitoring/prometheus/9090:9090; do
  IFS=/ read -r namespace service ports <<< "$spec"
  kubectl --kubeconfig "$config" --context "$kube_context" -n "$namespace" \
    port-forward --address 127.0.0.1 "svc/$service" "$ports" &
  pids+=("$!")
done
while true; do
  for pid in "${pids[@]}"; do
    kill -0 "$pid" 2>/dev/null || die "проброс остановился, проверь порты и готовность подов"
  done
  sleep 2
done
