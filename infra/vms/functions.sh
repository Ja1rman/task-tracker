#!/usr/bin/env bash
# Используем только локальный демон Multipass.
unset MULTIPASS_SERVER_ADDRESS
owner_file=${POTOK_VM_OWNER_FILE:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/.owner}

verify_vm() {
  local actual
  [[ -s $owner_file ]] || die "нет идентификатора $owner_file"
  actual=$(multipass exec "$1" -- sudo cat /etc/potok-owner)
  [[ -n $actual && $actual == "$(cat "$owner_file")" ]] || die "чужая ВМ $1"
}

control_address() {
  local ip
  ip=$(multipass info potok-control --format json | jq -er '.info["potok-control"].ipv4[0]')
  [[ $ip =~ ^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)[0-9.]+$ ]] || die "ожидался частный IPv4 ВМ"
  printf '%s\n' "$ip"
}

select_vms() {
  local ip
  verify_vm potok-control
  verify_vm potok-worker
  ip=$(control_address)
  config="$(dirname "$owner_file")/kubeconfig"
  kube_context=default
  # Используем только учётные данные из созданной и проверенной ВМ.
  multipass exec potok-control -- sudo cat /etc/rancher/k3s/k3s.yaml |
    sed "s@https://127.0.0.1:6443@https://$ip:6443@" > "$config.new"
  mv -f "$config.new" "$config"
  [[ $(kubectl --kubeconfig "$config" --context "$kube_context" config view --minify -o jsonpath='{.clusters[0].cluster.server}') == "https://$ip:6443" ]] ||
    die "ожидался API локального K3s на $ip"
  export NO_PROXY="$ip,${NO_PROXY:-}"
  export no_proxy="$ip,${no_proxy:-}"
}

load_vm_images() {
  local archive=$1 vm
  shift
  docker save --output "$archive" "$@"
  for vm in potok-control potok-worker; do
    multipass transfer "$archive" "$vm:/home/ubuntu/.potok/images.tar"
    multipass exec "$vm" -- sudo k3s ctr -n k8s.io images import /home/ubuntu/.potok/images.tar
    multipass exec "$vm" -- rm -f /home/ubuntu/.potok/images.tar
  done
}
