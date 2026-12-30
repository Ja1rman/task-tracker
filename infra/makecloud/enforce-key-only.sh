#!/usr/bin/env bash
# Выполняется от root после проверки ВМ и успешного входа по ключу.
set -euo pipefail
umask 077
expected=$1
client=$3
[[ "$(hostname -s)" == "$expected" && ${SUDO_USER:-} == ubuntu ]] ||
  { echo "Проверь имя хоста и вход под ubuntu" >&2; exit 1; }

dir=/etc/ssh/sshd_config.d
file="$dir/00-potok-key-only.conf"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
printf '%s' "$2" | base64 --decode > "$tmp/policy"
[[ -s $tmp/policy ]]
/usr/sbin/sshd -t
install -d -m 0755 "$dir"
if [[ -f $file ]]; then cp -p "$file" "$tmp/previous"; fi

check_sshd() {
  local effective rule
  /usr/sbin/sshd -t || return 1
  effective=$(/usr/sbin/sshd -T -C "user=ubuntu,host=$expected,addr=$client") || return 1
  while read -r rule; do
    grep -Fxiq "$rule" <<< "$effective" || return 1
  done < "$tmp/policy"
}

install -m 0644 "$tmp/policy" "$file"
if ! check_sshd || ! systemctl reload ssh.service; then
  if [[ -f "$tmp/previous" ]]; then cp -p "$tmp/previous" "$file"; else rm -f -- "$file"; fi
  echo "Не удалось применить SSH-политику, исходный файл восстановлен." >&2
  exit 1
fi
printf '%s: sshd — только publickey\n' "$expected"
