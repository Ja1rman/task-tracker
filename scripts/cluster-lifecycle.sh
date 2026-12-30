#!/usr/bin/env bash
set -euo pipefail
umask 077
# shellcheck source=scripts/cluster-common.sh
source "$(dirname "$0")/cluster-common.sh"

case ${1:-} in
  create)
    check_local_docker
    [[ ! -e $config && ! -e $config.id ]] || die "файлы доступа уже существуют, перезапись запрещена"
    clusters=$(kind get clusters)
    if grep -qx potok <<<"$clusters"; then
      die "кластер potok уже существует, автоматический импорт запрещён"
    fi
    kind create cluster --name potok --config "$repo/infra/kind.yaml" --kubeconfig "$config" --wait 180s
    docker inspect --type container --format '{{.Id}}' potok-control-plane > "$config.id"
    check_potok_target
    kube wait --for=condition=Ready node/potok-control-plane node/potok-worker --timeout=180s
    ;;
  destroy)
    check_local_docker
    check_potok_target
    kind delete cluster --name potok --kubeconfig "$config"
    rm -f -- "$config.id"
    if [[ -f $config ]]; then
      contexts=$(kubectl --kubeconfig "$config" config get-contexts -o name)
      [[ -n $contexts ]] || rm -f -- "$config"
    fi
    ;;
  *) die "ожидается create или destroy от Terraform" ;;
esac
