#!/usr/bin/env bash
# Подключение только к уже подготовленному K3s. Kubeconfig остаётся на control.
makecloud_ssh() {
  ssh -F "$POTOK_SSH_CONFIG" -T -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o ForwardAgent=no -o ConnectTimeout=15 "$@"
}

makecloud_kube() {
  local cmd='sudo -n k3s kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml' arg escaped="'\\''"
  # OpenSSH отправляет одну строку удалённой оболочке. Экранируем каждый аргумент.
  for arg in "$@"; do
    cmd+=" '${arg//\'/$escaped}'"
  done
  # Только команды с завершающим «-f -» читают поток. В CI stdin может содержать скрипт runner.
  if [[ ${!#} == - ]]; then
    makecloud_ssh potok-control "$cmd"
  else
    makecloud_ssh -n potok-control "$cmd"
  fi
}

select_makecloud() {
  [[ ${POTOK_SSH_CONFIG:-} == /* && -f $POTOK_SSH_CONFIG && -r $POTOK_SSH_CONFIG ]] ||
    die "нужен абсолютный путь POTOK_SSH_CONFIG к конфигурации SSH"
  jq -en --arg control "${POTOK_CONTROL_IP:-}" --arg worker "${POTOK_WORKER_IP:-}" '
    def private:
      test("^(10\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|192\\.168\\.)") and
      (split(".") | length == 4 and all(.[]; test("^(0|[1-9][0-9]{0,2})$") and tonumber <= 255));
    $control != $worker and ($control | private) and ($worker | private)
  ' >/dev/null || die "нужны разные частные IPv4 в POTOK_CONTROL_IP и POTOK_WORKER_IP"

  # Образы доступны только на worker. Проверяем, что control закрыт для обычных подов.
  makecloud_kube get nodes -o json |
    jq -e --arg control "$POTOK_CONTROL_IP" --arg worker "$POTOK_WORKER_IP" '
      def expected($name; $ip):
        .metadata.name == $name and
        any(.status.addresses[]; .type == "InternalIP" and .address == $ip) and
        any(.status.conditions[]; .type == "Ready" and .status == "True");
      (.items | length == 2) and
      any(.items[]; expected("potok-control"; $control) and
        any(.spec.taints[]?; .key == "node-role.kubernetes.io/control-plane" and .effect == "NoSchedule")) and
      any(.items[]; expected("potok-worker"; $worker) and
        .status.nodeInfo.operatingSystem == "linux" and .status.nodeInfo.architecture == "amd64" and
        (.spec.unschedulable | not) and
        all(.spec.taints[]?; .effect != "NoSchedule" and .effect != "NoExecute"))
    ' >/dev/null || die "проверьте имена, InternalIP, Ready и taints обеих нод K3s, worker нужен linux/amd64"
}

load_makecloud_images() {
  docker save "$@" |
    makecloud_ssh -o "HostName=$POTOK_WORKER_IP" -J potok-control potok-worker \
      'sudo -n k3s ctr -n k8s.io images import --platform linux/amd64 -'
}
