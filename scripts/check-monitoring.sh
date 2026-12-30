#!/usr/bin/env bash
# После port-forward svc/prometheus 9090:9090 откройте доску для первого запроса к API.
set -euo pipefail

url=${PROM_URL:-http://127.0.0.1:9090}
timeout=${PROM_TIMEOUT:-180}
if [[ ! $url =~ ^http://127\.0\.0\.1:([1-9][0-9]{0,4})/?$ ]] || (( BASH_REMATCH[1] > 65535 )); then
  echo 'PROM_URL должен иметь вид http://127.0.0.1:9090' >&2
  exit 2
fi
[[ $timeout =~ ^(0|[1-9][0-9]{0,3})$ ]] || { echo 'PROM_TIMEOUT задаётся в секундах (0–9999)' >&2; exit 2; }
for tool in jq curl; do
  command -v "$tool" >/dev/null || { echo "Нужен $tool" >&2; exit 2; }
done

prom_get() {
  curl --disable --noproxy '*' --max-time 5 --fail --silent "${url%/}/$1" "${@:2}"
}

# Один запрос даёт согласованный срез метрик. Для CPU нужны два сбора с интервалом 30 с.
query='{__name__=~"up|kube_node_status_condition|node:(cpu|ram|disk)_used:percent|potok_tasks|potok_http_requests_total"}'
check_metrics() {
  prom_get api/v1/query --get --data-urlencode "query=$query" | jq -er '
    def series($name): .[] | select(.metric.__name__ == $name);
    def up($job): series("up") | select(.metric.job == $job and .n == 1);
    def nodes: map(.metric.node | select(type=="string" and length>0)) | unique;
    def percent($kind): series("node:" + $kind + "_used:percent") | select(.n >= 0 and .n <= 100);
    def need(ok; msg): if ok then empty else msg end;
    def statuses($pod): [series("potok_tasks") | select(.metric.job=="backend" and .metric.pod==$pod and .n>=0) | .metric.status] | unique;
    select(.status=="success" and .data.resultType=="vector")
    | .data.result | map(.n = (.value[1] | tonumber?) | select(.n | isfinite))
    | ([up("node-exporter")] | nodes) as $nodes
    | ([up("backend").metric.pod | select(type=="string" and length>0)] | unique) as $pods
    | ([series("kube_node_status_condition") | select(.metric.condition=="Ready" and .metric.status=="true" and .n==1)] | nodes) as $ready
    | [
        (("prometheus","kube-state-metrics") as $job | need([up($job)] | length==1; "up " + $job)),
        need($nodes | length==2; "up node-exporter"),
        need($ready==$nodes; "Ready"),
        (("cpu","ram","disk") as $kind | need([percent($kind)] | nodes==$nodes; $kind)),
        need($pods | length==2; "up backend"),
        ($pods[] as $pod | need(statuses($pod)==["doing","done","review","todo"]; "potok_tasks")),
        need(any(series("potok_http_requests_total"); .metric.job=="backend" and .n>0 and (.metric.pod | IN($pods[])));
             "potok_http_requests_total (откройте доску)")
      ] as $missing
    | if ($missing | length)>0 then "Ожидание " + ($missing | unique | join(", "))
      else "OK Prometheus, kube-state-metrics, 2 узла Ready, 2 реплики API, potok_tasks и potok_http_requests_total",
        ($nodes[] as $node | $node + " " + ([("cpu","ram","disk") as $kind | percent($kind) | select(.metric.node==$node)
          | $kind + " " + ((.n*10 | round)/10 | tostring) + "%"] | join(", ")))
      end'
}

deadline=$((SECONDS + timeout))
previous=''
while true; do
  if [[ $(prom_get -/ready -o /dev/null -w '%{http_code}') != 200 ]]; then
    message="Ожидание готовности Prometheus на $url"
  elif ! message=$(check_metrics); then
    message="Нет корректного ответа Prometheus API на $url"
  elif [[ $message == 'OK '* ]]; then
    printf '%s\n' "$message"
    exit 0
  fi
  if [[ $message != "$previous" ]]; then echo "$message" >&2; previous=$message; fi
  (( SECONDS < deadline )) || { echo "Проверка не пройдена за $timeout с" >&2; exit 1; }
  sleep "$(( deadline - SECONDS < 5 ? deadline - SECONDS : 5 ))"
done
