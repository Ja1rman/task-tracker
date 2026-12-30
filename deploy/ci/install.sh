#!/usr/bin/env bash
# Однократная установка ограниченного обработчика на выделенных узлах проекта.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
: "${POTOK_SSH_CONFIG:?}" "${POTOK_CONTROL_IP:?}" "${POTOK_WORKER_IP:?}"
keys=${1:?Передайте каталог двух отдельных ключей runner и relay}
for key in runner relay; do
  [[ -f $keys/$key.pub && -f $keys/$key ]]
  [[ $(ssh-keygen -y -f "$keys/$key" | cut -d' ' -f1,2) == "$(cut -d' ' -f1,2 "$keys/$key.pub")" ]]
done
source scripts/cluster-common.sh
export POTOK_PROFILE=makecloud
select_cluster
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# Используем уже проверенные ключи хостов из административного соединения.
for role in worker control; do
  ssh -F "$POTOK_SSH_CONFIG" -o StrictHostKeyChecking=yes "potok-$role" \
    'cat /etc/ssh/ssh_host_ed25519_key.pub' |
    awk -v node="potok-$role" '$1=="ssh-ed25519" { print node, $1, $2 }' > "$work/$role.host"
  ssh-keygen -lf "$work/$role.host" >/dev/null
done
cp "$work/control.host" "$keys/control.host"

for role in worker control; do
  mkdir "$work/$role"
  if [[ $role == worker ]]; then
    cp deploy/ci/import-images.py "$work/$role/receive"
    prefix="from=\"$POTOK_CONTROL_IP\","
    key=relay
  else
    cp deploy/ci/release.sh "$work/$role/receive"
    cp "$keys/relay" "$work/worker.host" "$work/$role/"
    printf '%s\n' "$POTOK_WORKER_IP" > "$work/$role/worker.ip"
    prefix=''
    key=runner
  fi
  # SSH_ORIGINAL_COMMAND передаёт сервер при входе CI.
  # shellcheck disable=SC2016
  printf '%srestrict,command="sudo -n /usr/local/sbin/potok-receive \\"$SSH_ORIGINAL_COMMAND\\"" %s\n' \
    "$prefix" "$(cat "$keys/$key.pub")" > "$work/$role/authorized_keys"
  cp deploy/ci/setup-node.sh "$work/$role/"
  COPYFILE_DISABLE=1 tar -C "$work/$role" -czf - . |
    ssh -T -F "$POTOK_SSH_CONFIG" -o StrictHostKeyChecking=yes "potok-$role" \
      "set -eu; umask 077; tmp=\$(mktemp -d); trap 'rm -rf -- \"\$tmp\"' EXIT; tar -xzf - -C \"\$tmp\"; cd \"\$tmp\"; sudo -n bash setup-node.sh $role"
done
