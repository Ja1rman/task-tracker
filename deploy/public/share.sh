#!/bin/sh
# Только внутри пода Grafana. Никаких паролей в выводе или в аргументах curl.
set -eu
base=http://127.0.0.1:3000/api/dashboards/uid/potok
admin() {
  printf 'user = "admin:%s"\n' "$GF_SECURITY_ADMIN_PASSWORD" |
    curl --silent --fail --max-time 4 --config - "$@"
}
for _ in $(seq 1 36); do
  if admin "$base" >/dev/null; then
    if admin "$base/public-dashboards/" >/dev/null; then exit 0; fi
    if admin -H 'Content-Type: application/json' --data \
      "{\"share\":\"public\",\"accessToken\":\"$SHARE_ID\",\"isEnabled\":true,\"timeSelectionEnabled\":false,\"annotationsEnabled\":false}" \
      "$base/public-dashboards/" >/dev/null; then exit 0; fi
  fi
  sleep 3
done
echo 'Grafana dashboard sharing not ready' >&2
exit 1
