#!/usr/bin/env bash
set -euo pipefail
umask 077
# shellcheck source=scripts/cluster-common.sh
source "$(dirname "$0")/cluster-common.sh"
render_only=false
if [[ ${1:-} == --render ]]; then
  render_only=true
  shift
fi
[[ $# == 1 ]] || die "использование: $0 [--render] TAG"
tag=$1
[[ $tag =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,62}$ && $tag != latest ]] || die "нужен уникальный тег версии (до 63 символов)"
workdir=$(mktemp -d)
trap 'rm -rf -- "$workdir"' EXIT

# Временный overlay меняет оба образа и версию API, не редактируя файлы проекта.
cp -R "$repo/deploy/app" "$workdir/base"
cat > "$workdir/kustomization.yaml" <<YAML
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - base
images:
  - name: localhost/potok-frontend
    newTag: "$tag"
  - name: localhost/potok-backend
    newTag: "$tag"
patches:
  - target:
      kind: Deployment
      name: backend
    patch: |-
      apiVersion: apps/v1
      kind: Deployment
      metadata:
        name: backend
      spec:
        template:
          spec:
            containers:
              - name: backend
                env:
                  - name: APP_VERSION
                    value: "$tag"
YAML
kubectl kustomize "$workdir" > "$workdir/release.yaml"
if [[ $render_only == true ]]; then
  cat "$workdir/release.yaml"
  exit 0
fi

for tool in jq openssl docker; do
  command -v "$tool" >/dev/null || die "установите $tool"
done
select_cluster
build=(docker build)
if [[ ${POTOK_PROFILE:-kind} == vms ]]; then
  check_local_docker
  arch=$(multipass exec potok-worker -- dpkg --print-architecture)
  export DOCKER_DEFAULT_PLATFORM="linux/$arch"
elif [[ ${POTOK_PROFILE:-kind} == makecloud ]]; then
  check_local_docker
  build+=(--platform linux/amd64 --provenance=false --load)
fi
owner=$(kube get namespace potok --ignore-not-found -o json |
  jq -r '.metadata.labels["app.kubernetes.io/part-of"] // "external"')
[[ -z $owner || $owner == potok ]] || die "namespace potok принадлежит другому проекту"

for app in backend frontend; do
  "${build[@]}" --tag "localhost/potok-$app:$tag" "$repo/$app"
done
images=("localhost/potok-backend:$tag" "localhost/potok-frontend:$tag")
case ${POTOK_PROFILE:-kind} in
  vms) load_vm_images "$workdir/images.tar" "${images[@]}" ;;
  makecloud) load_makecloud_images "${images[@]}" ;;
  kind) kind load docker-image --name potok "${images[@]}" ;;
esac

if [[ -z $owner ]]; then
  kube create --save-config -f - < "$repo/deploy/app/namespace.yaml"
fi
secret=$(kube -n potok get secret potok-db --ignore-not-found -o name)
if [[ -z $secret ]]; then
  claim=$(kube -n potok get pvc data-postgres-0 --ignore-not-found -o name)
  [[ -z $claim ]] || die "PVC базы существует, восстановите прежний Secret potok-db"
  create_password_secret potok potok-db 32
fi
kube apply -f - < "$workdir/release.yaml"
for resource in statefulset/postgres deployment/backend deployment/frontend; do
  kube -n potok rollout status "$resource" --timeout=5m
done

# Ждём обновления endpoint'ов и проверяем версию через nginx, без открытых портов.
for attempt in {1..12}; do
  if kube --request-timeout=5s get --raw '/api/v1/namespaces/potok/services/http:frontend:http/proxy/api/version' |
      jq -e --arg tag "$tag" '.version == $tag' >/dev/null; then
    printf 'Установлена версия %s, профиль %s.\n' "$tag" "${POTOK_PROFILE:-kind}"
    exit 0
  fi
  printf 'Проверка версии %s/12 не прошла.\n' "$attempt" >&2
  sleep 2
done
die "NGINX не вернул ожидаемую версию $tag"
