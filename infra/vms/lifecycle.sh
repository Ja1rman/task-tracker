#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
# shellcheck source=scripts/cluster-common.sh
source ../../scripts/cluster-common.sh
# shellcheck source=infra/vms/functions.sh
source ./functions.sh
owner_file="$repo/infra/vms/.owner"
vms=(potok-control potok-worker)

launch_vm() {
  local vm=$1
  multipass launch 24.04 --name "$vm" --cpus 2 --memory "$2" --disk 16G
  multipass exec "$vm" -- mkdir -m 0700 /home/ubuntu/.potok
  multipass transfer "$owner_file" "$vm:/home/ubuntu/.potok/owner"
  multipass exec "$vm" -- sudo install -m 0600 /home/ubuntu/.potok/owner /etc/potok-owner
  verify_vm "$vm"
  multipass transfer install-k3s.sh "$vm:/home/ubuntu/.potok/install.sh"
}

existing=$(multipass list --format json | jq -r '.list[].name')
case ${1:-} in
  create)
    : "${K3S_VERSION:?запускайте через Terraform}"
    [[ ! -e $owner_file && ! -e kubeconfig ]] || die "сначала проверьте существующий стенд"
    for vm in "${vms[@]}"; do
      if grep -qx "$vm" <<<"$existing"; then die "уже существует ВМ $vm"; fi
    done
    openssl rand -hex 24 > "$owner_file"
    launch_vm potok-control 2G
    multipass exec potok-control -- sudo bash /home/ubuntu/.potok/install.sh "$K3S_VERSION" server
    launch_vm potok-worker 3G
    token=$(mktemp)
    trap 'rm -f -- "$token"' EXIT
    multipass exec potok-control -- sudo cat /var/lib/rancher/k3s/server/agent-token > "$token"
    multipass transfer "$token" potok-worker:/home/ubuntu/.potok/token
    server=$(control_address)
    multipass exec potok-worker -- sudo bash /home/ubuntu/.potok/install.sh "$K3S_VERSION" agent "$server"
    select_vms
    kube wait --for=create node/potok-worker --timeout=120s
    kube wait --for=condition=Ready node/potok-control node/potok-worker --timeout=300s
    kube label node potok-worker node-role.kubernetes.io/worker=true --overwrite
    ;;
  destroy)
    [[ -s $owner_file ]] || die "нет файла владельца ВМ"
    targets=()
    for vm in "${vms[@]}"; do
      if grep -qx "$vm" <<<"$existing"; then
        verify_vm "$vm"
        targets+=("$vm")
      fi
    done
    if (( ${#targets[@]} )); then multipass delete --purge "${targets[@]}"; fi
    rm -f -- "$owner_file" kubeconfig kubeconfig.new
    ;;
  *) die "ожидается create или destroy от Terraform" ;;
esac
