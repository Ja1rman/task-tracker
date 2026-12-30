#!/usr/bin/env bash
# Один сервис MakeCloud на один терминал. Закрытие SSH завершает port-forward.
set -euo pipefail
# shellcheck source=scripts/cluster-common.sh
source "$(dirname "$0")/cluster-common.sh"

usage="использование: $0 app|grafana|prometheus"
[[ $# == 1 ]] || die "$usage"
case $1 in
  app)        namespace=potok      service=frontend   local_port=8080 service_port=8080 ;;
  grafana)    namespace=monitoring service=grafana    local_port=3001 service_port=3000 ;;
  prometheus) namespace=monitoring service=prometheus local_port=9090 service_port=9090 ;;
  *) die "$usage" ;;
esac
[[ ${POTOK_PROFILE:-} == makecloud ]] || die "для SSH-туннеля задайте POTOK_PROFILE=makecloud"
select_cluster

control_port=$((10000 + local_port))
local_port=${POTOK_LOCAL_PORT:-$local_port}
if [[ ! $local_port =~ ^[1-9][0-9]{0,4}$ ]] || (( local_port > 65535 )); then
  die 'Укажи POTOK_LOCAL_PORT в диапазоне от 1 до 65535'
fi
printf 'После сообщения Forwarding from откройте http://127.0.0.1:%s/ (остановка по Ctrl+C).\n' "$local_port"
# Отдельный SSH без мультиплексирования. Через PTY Ctrl+C доходит до kubectl.
exec ssh -F "$POTOK_SSH_CONFIG" -tt -S none -o ControlMaster=no \
  -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ConnectTimeout=15 \
  -o ExitOnForwardFailure=yes -o ServerAliveInterval=20 -o ServerAliveCountMax=3 \
  -L "127.0.0.1:$local_port:127.0.0.1:$control_port" potok-control \
  "exec sudo -n k3s kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml -n $namespace port-forward --address 127.0.0.1 svc/$service $control_port:$service_port"
