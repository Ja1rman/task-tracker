#!/bin/bash
# Устанавливается на control. SSH передаёт только тег и поток двух образов.
set -euo pipefail
export PATH=/usr/local/bin:/usr/bin:/bin
export HOME=/root
umask 077
cd /etc/potok-ci
[[ $# == 1 && $1 =~ ^[a-f0-9]{40}-[0-9]{1,14}-[0-9]{1,5}$ ]] || exit 64
tag=$1
exec 9>/run/potok-release.lock
flock -n 9 || { echo 'Другой релиз уже выполняется' >&2; exit 1; }

kube() {
  k3s kubectl --kubeconfig=/etc/rancher/k3s/k3s.yaml -n potok "$@" </dev/null
}

revision() {
  kube get "deployment/$1" -o 'jsonpath={.metadata.annotations.deployment\.kubernetes\.io/revision}'
}

backend_revision=$(revision backend)
frontend_revision=$(revision frontend)
[[ $backend_revision =~ ^[0-9]+$ && $frontend_revision =~ ^[0-9]+$ ]]
[[ $(kube get namespace potok -o 'jsonpath={.metadata.labels.app\.kubernetes\.io/part-of}') == potok ]]

# Вторая пара ключей существует только на сервере. Worker принимает исключительно импорт.
timeout 480 ssh -T -F /dev/null -i relay -o IdentitiesOnly=yes -o BatchMode=yes \
  -o HostKeyAlias=potok-worker -o UserKnownHostsFile=/etc/potok-ci/worker.host \
  -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ConnectTimeout=15 \
  "potok-ci@$(cat worker.ip)" "$tag"

# shellcheck disable=SC2329,SC2317 # Обработчик EXIT.
rollback() {
  local result=$? app previous current
  trap - EXIT INT TERM
  ((result != 0)) || return 0
  echo 'Проверка релиза не прошла. Восстанавливаем предыдущие ревизии.' >&2
  for app in frontend backend; do
    current=$(kube get "deployment/$app" -o 'jsonpath={.spec.template.spec.containers[0].image}') || continue
    [[ $current == "localhost/potok-$app:$tag" ]] || continue
    previous=$backend_revision
    if [[ $app == frontend ]]; then previous=$frontend_revision; fi
    kube rollout undo "deployment/$app" --to-revision="$previous" || continue
    kube rollout status "deployment/$app" --timeout=150s || true
  done
  exit "$result"
}
trap rollback EXIT
trap 'exit 1' INT TERM
# Одним патчем меняем и образ API, и APP_VERSION, без промежуточного rollout.
kube patch deployment/backend --type=strategic --patch \
  "{\"spec\":{\"template\":{\"spec\":{\"containers\":[{\"name\":\"backend\",\"image\":\"localhost/potok-backend:$tag\",\"env\":[{\"name\":\"APP_VERSION\",\"value\":\"$tag\"}]}]}}}}"
kube set image deployment/frontend "frontend=localhost/potok-frontend:$tag"
for app in backend frontend; do
  kube rollout status "deployment/$app" --timeout=180s
done
# Читаем через NGINX. Содержимое задач в логи не попадает.
for attempt in {1..12}; do
  if kube --request-timeout=8s get --raw '/api/v1/namespaces/potok/services/http:frontend:http/proxy/api/board' |
    python3 -I -c 'import json,sys; b=json.load(sys.stdin); sys.exit(0 if b.get("version")==sys.argv[1] and isinstance(b.get("tasks"),list) else 1)' "$tag"; then
    echo "MakeCloud: NGINX, API, PostgreSQL OK ($tag)"
    trap - EXIT INT TERM
    exit 0
  fi
  echo "Ожидание новой версии ($attempt/12)"
  sleep 3
done
exit 1
