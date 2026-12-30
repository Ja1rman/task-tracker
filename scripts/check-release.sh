#!/usr/bin/env bash
# Запуск при активном port-forward сервиса frontend на 127.0.0.1:8080.
set -euo pipefail

fail() { printf 'Ошибка проверки: %s\n' "$*" >&2; exit 1; }
[[ $# -le 1 ]] || fail "использование: $0 [ВЕРСИЯ]"
port=${POTOK_LOCAL_PORT:-8080}
if [[ ! $port =~ ^[1-9][0-9]{0,4}$ ]] || (( port > 65535 )); then
  fail 'Проверь POTOK_LOCAL_PORT'
fi
for tool in curl jq openssl; do
  command -v "$tool" >/dev/null || fail "установите $tool"
done

request() {
  local method=$1 path=$2 expected=$3 result code
  shift 3
  result=$(curl --disable --noproxy '*' --silent --show-error --connect-timeout 3 --max-time 12 \
    --request "$method" --header 'Content-Type: application/json' --write-out '%{http_code}' \
    "$@" "http://127.0.0.1:$port$path") || return 1
  code=${result: -3}
  if [[ $code != "$expected" ]]; then
    printf '%s %s вернул HTTP %s, ожидался %s\n' "$method" "$path" "$code" "$expected" >&2
    return 1
  fi
  printf '%s\n' "${result%???}"
}

[[ $(request GET /healthz 200) == ok ]] || fail 'NGINX не готов'
[[ $(request GET / 200) == *'/app.js'* ]] || fail 'не найдена главная страница'
version=$(request GET /api/version 200 | jq -er '.version | strings | select(length > 0)') ||
  fail 'не удалось прочитать версию API'
[[ $# == 0 || $version == "${1:-}" ]] || fail "версия API $version, ожидалась ${1:-}"
printf 'NGINX и API доступны. Версия %s\n' "$version"

nonce=$(openssl rand -hex 16)
marker="potok-smoke-$nonce"
task_id=''
payload=$(jq -cn --arg mark "$marker" '{
  title: $mark, description: $mark, status: "todo", priority: "low",
  label: "Разработка", assignee: "", due: ""
}')

# Перед изменением и удалением сверяем оба маркера и ID. Если ответ POST
# потерян, разрешаем очистку только при единственном совпадении с маркерами.
own_task() {
  request GET /api/board 200 | jq -ec --arg mark "$marker" --arg id "$task_id" '
    select(.tasks | type == "array") |
    [.tasks[] | select(.title == $mark and .description == $mark)
      | select($id == "" or (.id | tostring) == $id)] |
    select(length == 1) | .[0] | select(.id | type == "number")'
}

remove_task() {
  local id
  id=$(own_task | jq -er '.id') || return 1
  [[ $id =~ ^[1-9][0-9]*$ ]] || return 1
  request DELETE "/api/tasks/$id" 204 >/dev/null || return 1
  request GET /api/board 200 | jq -e --argjson id "$id" \
    '(.tasks | type == "array") and all(.tasks[]; .id != $id)' >/dev/null
}

cleanup() {
  local status=$?
  trap - EXIT
  if ! remove_task; then
    printf 'Удаление временной задачи %s не подтверждено. Проверьте доску.\n' "$marker" >&2
    exit 1
  fi
  if [[ $status == 0 ]]; then
    printf 'Задача %s создана, переведена в работу и удалена. Проверка пройдена.\n' "$task_id"
  fi
  exit "$status"
}

request GET /api/board 200 | jq -e --arg version "$version" --arg mark "$marker" '
  .version == $version and (.tasks | type == "array") and
  all(.tasks[]; .title != $mark and .description != $mark)' >/dev/null || fail 'проверьте данные доски'

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
task_id=$(request POST /api/tasks 201 --data "$payload" | jq -er --argjson task "$payload" \
  'select(del(.id) == $task) | .id | numbers') || fail 'создание задачи'
[[ $task_id =~ ^[1-9][0-9]*$ ]] || fail 'некорректный ID'
own_task | jq -e --argjson task "$payload" 'del(.id) == $task' >/dev/null || fail 'чтение новой задачи'

updated=$(jq -c '.status = "doing"' <<<"$payload")
request PUT "/api/tasks/$task_id" 200 --data "$updated" | jq -e --argjson task "$updated" \
  --argjson id "$task_id" '.id == $id and del(.id) == $task' >/dev/null || fail 'изменение статуса'
own_task | jq -e --argjson task "$updated" 'del(.id) == $task' >/dev/null || fail 'чтение нового статуса'
