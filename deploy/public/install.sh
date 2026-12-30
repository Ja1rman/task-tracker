#!/usr/bin/env bash
set -euo pipefail
umask 077
# shellcheck source=scripts/cluster-common.sh
source "$(dirname "$0")/../../scripts/cluster-common.sh"
[[ ${POTOK_PROFILE:-} == makecloud ]] || die 'нужен POTOK_PROFILE=makecloud'
host=${1:?Укажите публичный IPv4 control}
jq -en --arg ip "$host" '$ip | test("^[0-9]+([.][0-9]+){3}$") and (split(".") | all(.[]; length <= 3 and tonumber <= 255))' >/dev/null || die 'проверь IPv4'
select_cluster
kube -n monitoring get secret grafana-admin -o name
makecloud_ssh -n potok-control 'sudo -n install -d -o 10002 -g 10002 -m 0700 /var/lib/potok-edge'
if [[ -z $(kube -n monitoring get secret potok-share --ignore-not-found -o name) ]]; then
  openssl rand -hex 16 | jq -Rce 'select(length==32) | {apiVersion:"v1",kind:"Secret",metadata:{name:"potok-share"},stringData:{id:.}}' |
    kube -n monitoring create -f -
fi
kubectl -n monitoring create configmap potok-public-host --from-literal=host="$host" --dry-run=client -o yaml | kube apply -f -
kubectl kustomize "$repo/deploy/public" | kube apply -f -
kube -n monitoring rollout restart deployment/potok-web
for app in grafana potok-web; do
  kube -n monitoring rollout status "deployment/$app" --timeout=240s
done
