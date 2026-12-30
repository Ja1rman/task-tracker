#!/bin/bash
# Выполняется установщиком администратором, не вызывается из GitHub Actions.
set -euo pipefail
[[ $EUID == 0 && ($1 == control || $1 == worker) && $(hostname -s) == "potok-$1" ]]
umask 077
home=/var/lib/potok-ci
if id potok-ci >/dev/null 2>&1; then
  [[ -f /etc/potok-ci/installed && $(getent passwd potok-ci | cut -d: -f6) == "$home" ]] || exit 1
else
  [[ ! -e $home && ! -e /etc/potok-ci && ! -e /etc/sudoers.d/potok-ci && ! -e /usr/local/sbin/potok-receive ]]
  useradd --system --no-create-home --home-dir "$home" --shell /bin/sh potok-ci
fi
install -d -o root -g root -m 0755 "$home" "$home/.ssh"
install -d -m 0700 /etc/potok-ci
if [[ $1 == control ]]; then
  install -m 0600 relay worker.ip worker.host /etc/potok-ci/
fi
install -o root -g root -m 0755 receive /usr/local/sbin/potok-receive
printf '%s\n' 'potok-ci ALL=(root) NOPASSWD: /usr/local/sbin/potok-receive' > ci-sudo
visudo -cf ci-sudo
install -m 0440 ci-sudo /etc/sudoers.d/potok-ci
install -o root -g root -m 0644 authorized_keys "$home/.ssh/authorized_keys"
touch /etc/potok-ci/installed
printf 'Installed limited potok-ci receiver on %s\n' "$1"
