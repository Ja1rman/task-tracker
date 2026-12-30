# Развёртывание «Потока» в MakeCloud

Профиль `makecloud` использует готовый двухузловой K3s. Оба узла должны быть `Ready`. На `potok-control` нужен taint `node-role.kubernetes.io/control-plane:NoSchedule`. Узел `potok-worker` должен принимать обычные поды и работать под Linux на amd64. PostgreSQL использует класс хранения по умолчанию.

На Mac или выделенном shell-runner нужны Bash, OpenSSH, jq, OpenSSL, kubectl с Kustomize и локальный Docker с Buildx и поддержкой `linux/amd64`. Подготовьте отдельный файл SSH с алиасами `potok-control` и `potok-worker`. Для worker укажите его частный IP и `ProxyJump potok-control`. Для обоих хостов задайте `StrictHostKeyChecking yes`, `BatchMode yes` и `ForwardAgent no`. Заранее сверьте ключи хостов и сохраните их в known_hosts. На узлах должен работать `sudo -n` для команд K3s.

## Установка из корня проекта

Замените примеры адресов на частные `InternalIP` из K3s, укажите абсолютный путь к файлу SSH и выберите новый тег для каждой сборки.

```bash
export POTOK_PROFILE=makecloud
export POTOK_SSH_CONFIG="$HOME/.ssh/potok-config"
export POTOK_CONTROL_IP=10.10.0.10
export POTOK_WORKER_IP=10.10.0.11

./scripts/cluster-deploy.sh --render 1.0.0
bash -euo pipefail -c 'source scripts/cluster-common.sh; select_cluster; kube get nodes -o wide'
./scripts/cluster-deploy.sh 1.0.0
./deploy/monitoring/install.sh
```

`--render` работает локально. Следующая команда проверяет кластер без изменений. При установке Docker собирает оба образа и отправляет их по SSH в containerd на worker. Скрипт применяет манифесты через `k3s kubectl` на control, ждёт готовности подов и сверяет версию API через NGINX. Kubeconfig остаётся на control. Пароли передаются в Secret через стандартный ввод. Если у PostgreSQL уже есть том, а Secret `potok-db` отсутствует, восстановите прежний Secret перед повторным запуском.

## Доступ с Mac

Откройте отдельный терминал для каждого нужного сервиса. В каждом терминале задайте четыре переменные из примера выше и выполните одну команду из таблицы.

| Сервис | Команда | Адрес на Mac |
| --- | --- | --- |
| Доска | `./scripts/cluster-access.sh app` | [Открыть доску](http://127.0.0.1:8080/) |
| Grafana | `./scripts/cluster-access.sh grafana` | [Дашборд «Поток»](http://127.0.0.1:3001/d/potok) |
| Prometheus | `./scripts/cluster-access.sh prometheus` | [Проверить сбор метрик](http://127.0.0.1:9090/targets) |

Дождитесь сообщения `Forwarding from` и откройте ссылку из таблицы. Порты привязаны к `127.0.0.1` на Mac и на control. Оставьте терминал открытым на время работы. Нажмите Ctrl+C в нём, чтобы закрыть туннель и остановить `kubectl port-forward`. После замены пода при обновлении повторите команду, если соединение закрылось.

Для одновременного просмотра kind и облака можно передать собственный номер локального порта. На проверочном Mac для MakeCloud использованы следующие команды, каждая в отдельном терминале с теми же переменными окружения.

```bash
POTOK_LOCAL_PORT=18080 ./scripts/cluster-access.sh app
POTOK_LOCAL_PORT=13001 ./scripts/cluster-access.sh grafana
POTOK_LOCAL_PORT=19090 ./scripts/cluster-access.sh prometheus
```

[Приложение](http://127.0.0.1:18080/) · [Grafana](http://127.0.0.1:13001/d/potok) · [Prometheus](http://127.0.0.1:19090/targets)

Для входа в Grafana используй пользователя `admin`. Получить пароль можно через Kubernetes Secret в личном терминале, не помещая его в отчёт.

```bash
ssh -F "$POTOK_SSH_CONFIG" potok-control 'sudo -n k3s kubectl -n monitoring get secret grafana-admin -o jsonpath={.data.password}' | base64 -d
echo
```

## Диагностика SSH, UFW и K3s

На обеих ВМ входите по SSH под именем `ubuntu` с ключом. Пароль пользователя не задан. В консоли VNC приглашение `login:` относится к локальному входу в Ubuntu. Ключ SSH и пароль от панели MakeCloud там не действуют.

Выполните на Mac. Вторая команда SSH использует [ProxyJump](https://man.openbsd.org/ssh#J) через control.

```bash
checks='
  hostname
  id -un
  systemctl --no-pager --plain list-units --all ssh.service ssh.socket
  sudo -n ss -lntp "sport = :22"
  sudo -n sshd -T | grep -E "^(port|authenticationmethods|pubkeyauthentication|passwordauthentication|kbdinteractiveauthentication|permitrootlogin) "
  if command -v ufw >/dev/null; then sudo -n ufw status verbose; else echo "UFW не установлен"; fi
'
ssh -F "$POTOK_SSH_CONFIG" -o ConnectTimeout=10 potok-control "$checks"
ssh -F "$POTOK_SSH_CONFIG" -o ConnectTimeout=10 -J potok-control potok-worker "$checks"
```

В выводе `ss` ожидается `LISTEN` на TCP 22. В [настройках sshd](https://man.openbsd.org/sshd#T) проверьте `authenticationmethods publickey`, `passwordauthentication no` и `permitrootlogin no` согласно [политике проекта](../infra/makecloud/key-only.conf). [Статус UFW](https://ubuntu.com/server/docs/how-to/security/firewalls/) показывает правила внутри ВМ. При тайм-ауте проверьте привязку текущего публичного IP к control, его `HostName` в SSH-конфигурации и входящие правила TCP 22 в MakeCloud.

После установки K3s проверьте обе службы, состояние узлов и подов, затем метрики CPU и памяти.

```bash
ssh -F "$POTOK_SSH_CONFIG" -J potok-control potok-worker 'systemctl is-active k3s-agent'
ssh -F "$POTOK_SSH_CONFIG" potok-control '
  systemctl is-active k3s
  sudo -n k3s kubectl get nodes -o wide
  sudo -n k3s kubectl get pods -A -o wide
  sudo -n k3s kubectl top nodes
'
```

Ожидаются две службы `active` и два узла `Ready`. Для проверки Prometheus откройте туннели `app` и `prometheus`, загрузите доску в браузере и выполните на Mac `./scripts/check-monitoring.sh`. Для альтернативных портов используйте `PROM_URL=http://127.0.0.1:19090 ./scripts/check-monitoring.sh` и `POTOK_LOCAL_PORT=18080 ./scripts/check-release.sh 2.0.0`.

## GitHub Actions

После первичного развёртывания следуйте [инструкции по CI/CD](ci-cd.md). При обновлении GitHub Actions проверяет новую версию через внутренний API кластера.
