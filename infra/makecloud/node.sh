#!/usr/bin/env bash
# Выполняется на узле через sudo. Предназначен только для отдельной пары ВМ.
set -euo pipefail
umask 077
action=$1 role=$2 ip=$3 control=$4 version=$5
name="potok-$role"
dir=/etc/rancher/k3s
marker="$dir/potok-owner"
token="$dir/potok-agent-token"
fail() { printf '%s: %s\n' "$name" "$1" >&2; exit 1; }

[[ $(hostname -s) == "$name" ]] || fail 'Проверь имя хоста и SSH-псевдоним'
for cmd in ip systemctl openssl curl timeout; do
  command -v "$cmd" >/dev/null || fail "Требуется $cmd"
done
iface=$(ip -o -4 addr show scope global | awk -v ip="$ip" '{split($4, a, "/"); if (a[1] == ip) print $2}')
[[ $iface =~ ^[a-zA-Z0-9_.-]+$ ]] || fail "Не найден интерфейс частного IP $ip"
identity="$name $ip $control $version"
if [[ -f $marker ]]; then
  [[ $(cat "$marker") == "$identity" ]] || fail 'Изменились адреса, роль или версия. Нужна отдельная процедура миграции.'
else
  for path in "$dir" /var/lib/rancher/k3s /etc/rancher/node /etc/kubernetes /usr/local/bin/k3s /etc/systemd/system/k3s{,-agent}.service; do
    [[ ! -e $path ]] || fail "Уже существует $path. Проверь назначение ВМ"
  done
fi
case $action in
  check) exit 0 ;;
  verify)
    k3s kubectl wait --for=create node/potok-worker --timeout=180s
    k3s kubectl wait --for=condition=Ready node/potok-control node/potok-worker --timeout=300s
    k3s kubectl label node potok-worker node-role.kubernetes.io/worker=true --overwrite
    k3s kubectl get nodes -o wide
    exit 0 ;;
  install|prepare) ;;
  *) fail 'Неизвестный шаг' ;;
esac
if [[ ! -f $marker ]]; then
  install -d -m 0700 "$dir"
  printf '%s\n' "$identity" > "$marker"
fi
if [[ $action == prepare ]]; then exit 0; fi

args=(--node-name "$name" --node-ip "$ip" --flannel-iface "$iface")
if [[ $role == control ]]; then
  service=k3s
  # Отдельный секрет для подключения агентов, без передачи серверного токена.
  if [[ ! -s $token ]]; then openssl rand -hex 32 > "$token"; fi
  args=(server "${args[@]}" --advertise-address "$ip" --agent-token-file "$token"
    --disable traefik --disable servicelb --node-taint node-role.kubernetes.io/control-plane=true:NoSchedule)
else
  service=k3s-agent
  [[ -s $token ]] || fail 'Не получен токен подключения'
  args=(agent "${args[@]}" --server "https://$control:6443" --token-file "$token")
fi
installer=$(mktemp)
trap 'rm -f -- "$installer"' EXIT
curl -fsSL --connect-timeout 15 --max-time 90 --retry 2 --proto '=https' --proto-redir '=https' \
  "https://raw.githubusercontent.com/k3s-io/k3s/$version/install.sh" -o "$installer"
INSTALL_K3S_VERSION="$version" timeout 600 sh "$installer" "${args[@]}"
timeout 180 systemctl start "$service"
systemctl is-active --quiet "$service"
if [[ $role == control ]]; then
  k3s kubectl wait --for=create node/potok-control --timeout=180s
  k3s kubectl wait --for=condition=Ready node/potok-control --timeout=300s
fi
