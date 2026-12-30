#!/usr/bin/env bash
# Общие проверки для kind и K3s (Multipass или MakeCloud).
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
config="$repo/infra/kubeconfig"
kube_context=kind-potok
export KIND_EXPERIMENTAL_PROVIDER=docker

die() {
  printf 'Ошибка: %s\n' "$*" >&2
  exit 1
}

check_local_docker() {
  local endpoint
  if [[ -n ${DOCKER_HOST:-} && ${DOCKER_HOST} != unix://* ]]; then
    die "удалённый DOCKER_HOST запрещён"
  fi
  endpoint=$(docker context inspect --format '{{.Endpoints.docker.Host}}')
  [[ $endpoint == unix://* ]] || die "нужен локальный Docker через Unix-сокет"
  unset BUILDX_BUILDER BUILDKIT_HOST
}

kube() {
  if [[ $kube_context == makecloud ]]; then
    makecloud_kube "$@"
  else
    kubectl --kubeconfig "$config" --context "$kube_context" "$@"
  fi
}

# Передаём пароль только через stdin. При сбое генератора не создаём пустой Secret.
create_password_secret() {
  local namespace=$1 name=$2 bytes=$3
  openssl rand -hex "$bytes" |
    jq -Rce --arg name "$name" --argjson size "$((2 * bytes))" '
      select(length == $size) |
      {apiVersion:"v1", kind:"Secret", metadata:{name:$name}, stringData:{password:.}}' |
    kube -n "$namespace" create -f -
}

select_cluster() {
  case ${POTOK_PROFILE:-kind} in
    kind)
      config=${POTOK_KUBECONFIG:-$config}
      check_local_docker
      check_potok_target
      kube get nodes potok-control-plane potok-worker
      ;;
    vms)
      # shellcheck source=infra/vms/functions.sh
      source "$repo/infra/vms/functions.sh"
      select_vms
      kube get nodes potok-control potok-worker
      ;;
    makecloud)
      # shellcheck source=scripts/cluster-makecloud.sh
      source "$repo/scripts/cluster-makecloud.sh"
      select_makecloud
      kube_context=makecloud
      ;;
    *) die "POTOK_PROFILE должен быть kind, vms или makecloud" ;;
  esac
}

check_potok_target() {
  local expected actual server
  [[ -f $config && -f $config.id ]] || die "нет $config или $config.id, проверьте состояние Terraform"
  expected=$(cat "$config.id")
  actual=$(docker inspect --type container --format '{{.Id}}' potok-control-plane)
  [[ -n $expected && $expected == "$actual" ]] || die "ID control-plane не совпал с созданным Terraform"
  server=$(kube config view --minify -o jsonpath='{.clusters[0].cluster.server}')
  [[ $server =~ ^https://127\.0\.0\.1:[0-9]+$ ]] || die "API Kubernetes должен быть на 127.0.0.1"
}
