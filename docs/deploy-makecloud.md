# Установка «Потока» в MakeCloud

На [двух узлах K3s](../infra/makecloud/README.md) должен быть статус `Ready`. На компьютере администратора нужны OpenTofu, Bash, OpenSSH, jq, OpenSSL, kubectl с Kustomize и Docker Buildx с поддержкой `linux/amd64`.

Выполните команды из корня проекта. Первые четыре переменные нужны также для SSH-туннелей и настройки CI/CD. Частные адреса берутся из вывода Terraform. Для каждого выпуска выбирайте новый тег.

```bash
export POTOK_PROFILE=makecloud
export POTOK_SSH_CONFIG="$HOME/.ssh/potok-config"
export POTOK_CONTROL_IP="$(tofu -chdir=infra/makecloud/create output -json nodes | jq -er .control)"
export POTOK_WORKER_IP="$(tofu -chdir=infra/makecloud/create output -json nodes | jq -er .worker)"
./scripts/cluster-deploy.sh 2.0.0
./deploy/monitoring/install.sh
```

[Скрипт выпуска](../scripts/cluster-deploy.sh) собирает образы NGINX и Go API, [передаёт их по SSH](../scripts/cluster-makecloud.sh) в containerd на worker и применяет [манифесты Kubernetes](../deploy/app). Затем ждёт готовности PostgreSQL и обеих реплик каждого Deployment и сверяет тег через `GET /api/version`.

Для публичного стенда с `public_web = true` установите [Caddy и гостевой дашборд](../deploy/public/README.md). При последующих изменениях мониторинга используйте этот же сценарий, чтобы сохранить внешний доступ к дашборду. Релизы приложения после первой установки выполняет [GitHub Actions](ci-cd.md).

## Доступ администратора

[Скрипт доступа](../scripts/cluster-access.sh) открывает сервис только на локальном интерфейсе. Запускайте каждый туннель в отдельном терминале с переменными выше. Для остановки нажмите Ctrl+C.

| Сервис | Команда | Локальный адрес |
| --- | --- | --- |
| Рабочая доска | `./scripts/cluster-access.sh app` | [Поток](http://127.0.0.1:8080/) |
| Grafana | `./scripts/cluster-access.sh grafana` | [Дашборд](http://127.0.0.1:3001/d/potok) |
| Prometheus | `./scripts/cluster-access.sh prometheus` | [Источники метрик](http://127.0.0.1:9090/targets) |

Для входа в Grafana через туннель используйте логин `admin`. Пароль хранится в Secret `grafana-admin` пространства имён `monitoring`. [Компоненты и правила оповещений](../deploy/monitoring/README.md)
