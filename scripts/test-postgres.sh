#!/usr/bin/env bash
# Один временный PostgreSQL, случайный порт на loopback, данные только в RAM.
set -euo pipefail
cd "$(dirname "$0")/../backend"
# shellcheck source=scripts/cluster-common.sh
source ../scripts/cluster-common.sh
check_local_docker

password=$(openssl rand -hex 24)
container=$(docker run --rm --detach --pull=never \
  --tmpfs /var/lib/postgresql/data:rw,size=192m \
  --publish 127.0.0.1::5432 -e POSTGRES_PASSWORD="$password" postgres:17-alpine)
trap 'docker stop --time 2 "$container" >/dev/null' EXIT
port=$(docker port "$container" 5432/tcp)
[[ $port =~ ^127\.0\.0\.1:[0-9]+$ ]] || die 'ожидался локальный адрес порта'

for attempt in {1..30}; do
  if docker exec "$container" pg_isready -h 127.0.0.1 -U postgres >/dev/null; then
    TEST_DATABASE_URL="postgres://postgres:$password@$port/postgres?sslmode=disable" \
      go test -tags=integration -run '^TestPostgres$' -count=1 -v ./...
    exit 0
  fi
  sleep 1
done
die "база не запустилась за $attempt попыток"
