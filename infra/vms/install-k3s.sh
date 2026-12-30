#!/usr/bin/env bash
# Выполняется внутри новой Ubuntu VM. В сеть уходят только запросы на загрузку.
set -euo pipefail
version=$1
role=$2
case $(dpkg --print-architecture) in
  amd64) arch=amd64; asset=k3s ;;
  arm64) arch=arm64; asset=k3s-arm64 ;;
  *) echo 'Поддерживаются только amd64 и arm64' >&2; exit 1 ;;
esac
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
release="https://github.com/k3s-io/k3s/releases/download/$version"
for file in "$asset" "sha256sum-$arch.txt"; do
  curl -fsSL --retry 3 --proto '=https' --proto-redir '=https' "$release/$file" -o "$file"
done
sha256sum --check --ignore-missing "sha256sum-$arch.txt"
install -m 0755 "$asset" /usr/local/bin/k3s

case $role in
  server)
    args="server --disable traefik --disable servicelb --node-taint node-role.kubernetes.io/control-plane=true:NoSchedule"
    ;;
  agent)
    install -d -m 0700 /etc/rancher/k3s
    install -m 0600 /home/ubuntu/.potok/token /etc/rancher/k3s/token
    rm -f /home/ubuntu/.potok/token
    args="agent --server https://$3:6443 --token-file /etc/rancher/k3s/token"
    ;;
  *) exit 1 ;;
esac

cat > /etc/systemd/system/k3s.service <<UNIT
[Unit]
Description=K3s for Potok
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
Delegate=yes
KillMode=process
TasksMax=infinity
LimitNOFILE=1048576
TimeoutStartSec=300
Restart=always
RestartSec=5
ExecStartPre=-/sbin/modprobe overlay
ExecStartPre=-/sbin/modprobe br_netfilter
ExecStart=/usr/local/bin/k3s $args

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now k3s.service
