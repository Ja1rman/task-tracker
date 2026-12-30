#!/usr/bin/env bash
# Локальная часть. OpenSSH использует адреса и ключи из ~/.ssh/config.
set -euo pipefail
cd "$(dirname "$0")"
: "${CONTROL_IP:?}" "${WORKER_IP:?}" "${K3S_VERSION:?}"
[[ $K3S_VERSION =~ ^v1\.[0-9]+\.[0-9]+\+k3s[0-9]+$ ]]
[[ $CONTROL_IP =~ ^[0-9.]+$ && $WORKER_IP =~ ^[0-9.]+$ && $CONTROL_IP != "$WORKER_IP" ]]

remote() {
  local host=$1
  shift
  local opts=()
  if [[ -n ${POTOK_SSH_CONFIG:-} ]]; then
    [[ $POTOK_SSH_CONFIG == /* && -f $POTOK_SSH_CONFIG ]] || exit 1
    opts=(-F "$POTOK_SSH_CONFIG")
  fi
  ssh ${opts[@]+"${opts[@]}"} -S none -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no \
    -o PreferredAuthentications=publickey -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no \
    -o ConnectTimeout=15 -o ServerAliveInterval=30 "$host" sudo -n "$@"
}

node() {
  local role=$1 action=$2 ip=$CONTROL_IP
  if [[ $role == worker ]]; then ip=$WORKER_IP; fi
  remote "potok-$role" bash -s -- "$action" "$role" "$ip" "$CONTROL_IP" "$K3S_VERSION" < node.sh
}

enforce_keys() {
  local host=potok-$1 policy
  policy=$(base64 < key-only.conf | tr -d '\n')
  # Подставить адрес SSH-клиента на самой ВМ до вызова sudo.
  # shellcheck disable=SC2016
  remote "$host" bash -s -- "$host" "$policy" '"${SSH_CONNECTION%% *}"' < enforce-key-only.sh
  remote "$host" true </dev/null
}

case ${1:-} in
  ssh-control|ssh-worker)
    role=${1#ssh-}
    node "$role" check
    enforce_keys "$role"
    ;;
  control)
    # Обе машины должны соответствовать плану ещё до первой установки.
    node control check
    enforce_keys control
    node worker check
    enforce_keys worker
    node control install
    ;;
  worker)
    node control check
    node worker prepare
    # Токен идёт из одного SSH-канала прямо в другой, минуя HCL и state.
    remote potok-control cat /var/lib/rancher/k3s/server/agent-token |
      remote potok-worker "bash -ceu '
        umask 077
        cd /etc/rancher/k3s
        cat > potok-agent-token.next
        grep -Eq \"^K10[0-9a-f]{64}::[^[:space:]]+$\" potok-agent-token.next
        mv -f potok-agent-token.next potok-agent-token
      '"
    node worker install
    node control verify
    ;;
  *) echo 'Ожидается control, worker, ssh-control или ssh-worker' >&2; exit 1 ;;
esac
