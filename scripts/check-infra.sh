#!/usr/bin/env bash
# Статические проверки. Нет обращения к kube-apiserver или запуска контейнеров.
set -euo pipefail
cd "$(dirname "$0")/.."
export CHECKPOINT_DISABLE=1
if command -v terraform >/dev/null; then tf=terraform; else tf=tofu; fi
for dir in infra infra/vms infra/makecloud; do
  "$tf" -chdir="$dir" fmt -check
  "$tf" -chdir="$dir" init -backend=false -input=false -no-color >/dev/null
  "$tf" -chdir="$dir" validate -no-color
done
shellcheck -x scripts/*.sh deploy/monitoring/install.sh infra/vms/*.sh infra/makecloud/*.sh deploy/ci/*.sh deploy/public/*.sh
POSTGRES_PASSWORD=validation docker compose config --quiet
yq -e '.jobs.deploy.needs == "build" and .jobs.build.needs == "verify" and .jobs.deploy.environment == "production"' .github/workflows/ci-cd.yml >/dev/null
python3 -IB scripts/test-import-images.py
echo 'ShellCheck, Compose и структура YAML для CI проверены'

for tag in 1.0.0 2.0.0; do
  ./scripts/cluster-deploy.sh --render "$tag" | yq -o=json '.' | jq -se --arg tag "$tag" '
    [ .[] | select(.kind=="Deployment") ] as $apps |
    ($apps | length == 2) and
    (all($apps[]; . as $app | .spec.replicas == 2 and
      .spec.template.spec.containers[0].image == ("localhost/potok-" + $app.metadata.name + ":" + $tag))) and
    (any($apps[]; .metadata.name == "backend" and
      any(.spec.template.spec.containers[0].env[]; .name == "APP_VERSION" and .value == $tag))) and
    (any(.[]; .kind == "StatefulSet" and .metadata.name == "postgres" and .spec.volumeClaimTemplates[0].metadata.name == "data"))
  ' >/dev/null
  echo "Манифесты $tag проверены"
done

kubectl kustomize deploy/monitoring | yq -o=json '.' | jq -se '
  any(.[]; .kind=="DaemonSet" and .metadata.name=="node-exporter") and
  any(.[]; .kind=="ConfigMap" and .data["rules.yml"] != null) and
  any(.[]; .kind=="ConfigMap" and .data["potok.json"] != null) and
  ([.[] | select(.kind=="Deployment") | .metadata.name] | sort == ["grafana","kube-state-metrics","prometheus"])
' >/dev/null
jq -e '(.panels | length) >= 10 and all(.panels[]; .targets[0].expr != null)' deploy/monitoring/potok.json >/dev/null
yq -e '.groups[0].rules | map(select(has("alert"))) | length >= 9' deploy/monitoring/rules.yml >/dev/null
if command -v promtool >/dev/null; then
  promtool check rules deploy/monitoring/rules.yml
else
  echo 'promtool отсутствует. Синтаксис PromQL не проверен.'
fi
echo 'Манифесты мониторинга, дашборд и структура правил проверены'
