# Мониторинг «Потока»

Одни и те же манифесты Kustomize подходят для kind и K3s в двух локальных ВМ. Дашборд Grafana «Поток · Кластер и приложение» содержит десять панелей. Они показывают готовность узлов и реплик, число работающих подов, CPU, RAM, корневой диск, нагрузку на API, HTTP-коды, задачи по статусам и число активных оповещений.

| Компонент | Что делает |
| --- | --- |
| node-exporter | DaemonSet на обоих узлах, включая control-plane. Читает `/proc`, `/sys` и корневую файловую систему узла через тома только для чтения. |
| kube-state-metrics | Читает состояние Node, Pod, Deployment и StatefulSet через API Kubernetes. |
| Prometheus | Каждые 30 секунд собирает метрики экспортёров и всех подов API. Вычисляет показатели и проверяет [правила](rules.yml). |
| Grafana | Получает источник данных и [дашборд](potok.json) из ConfigMap при запуске. Для задач берётся максимум по репликам API, поскольку они читают одну БД. |

На macOS оба узла kind работают в общей Linux-ВМ Docker Desktop. Значения CPU, RAM и диска могут совпадать, а графики могут накладываться друг на друга. Для измерения нагрузки двух отдельных машин выберите [K3s с Multipass](../../infra/vms/README.md). В этом профиле каждый экспортёр читает показатели своей ВМ.

## Проверка файлов без кластера

Выполняйте команды из корня проекта.

```sh
kubectl kustomize deploy/monitoring >/dev/null
jq -e '.panels | length == 10' deploy/monitoring/potok.json
shellcheck -x deploy/monitoring/install.sh
```

Если локально установлен `promtool`, синтаксис правил можно дополнительно проверить командой `promtool check rules deploy/monitoring/rules.yml`.

## Установка на локальный стенд

Сначала разверните приложение в выбранном профиле. При первом старте Kubernetes загружает образы, если их ещё нет на узлах. Нужен также OpenSSL для генерации пароля.

**Для [kind](../../infra/README.md)** скрипт проверяет ID локального контейнера control-plane и адрес API, обращается к контексту `kind-potok` из `infra/kubeconfig` и ожидает готовности ресурсов.

```sh
./deploy/monitoring/install.sh
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n monitoring get pods -o wide
```

В случае отдельного рабочего каталога CI можно передать абсолютный путь к kubeconfig через `POTOK_KUBECONFIG`. Рядом с ним должен находиться созданный проектом файл с окончанием `.id`. Тот же путь укажите в дальнейших командах вместо `infra/kubeconfig`.

**Для [K3s](../../infra/vms/README.md)** скрипт проверяет обе ВМ Multipass и получает kubeconfig от `potok-control`.

```sh
POTOK_PROFILE=vms ./deploy/monitoring/install.sh
kubectl --kubeconfig infra/vms/kubeconfig -n monitoring get pods -o wide
```

Для K3s во всех командах ниже замените `--kubeconfig infra/kubeconfig --context kind-potok` на `--kubeconfig infra/vms/kubeconfig`. Если задана переменная `POTOK_VM_OWNER_FILE`, файл `kubeconfig` будет рядом с указанным файлом владельца.

## Просмотр метрик

У Grafana логин `admin`. Для просмотра пароля выполните команду в личном терминале. Исключите пароль из скриншотов и отчёта.

```sh
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n monitoring get secret grafana-admin \
  -o go-template='{{.data.password | base64decode}}{{"\n"}}'
```

В двух терминалах запустите проброс портов. Оба сервиса доступны только через локальный интерфейс.

```sh
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n monitoring port-forward svc/grafana 3001:3000
```

```sh
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n monitoring port-forward svc/prometheus 9090:9090
```

1. В [Prometheus Targets](http://127.0.0.1:9090/targets) дождитесь состояния **UP** у обоих экспортёров узлов, kube-state-metrics, Prometheus и реплик backend.
2. Создайте и переместите задачу на доске. Через две-три минуты откройте [дашборд Grafana](http://127.0.0.1:3001/d/potok). Для графиков скорости запросов и CPU нужны хотя бы два измерения. Проверьте обе строки узлов в легенде каждого графика.
3. Откройте [Prometheus Alerts](http://127.0.0.1:9090/alerts). Контролируются потеря метрик, недоступность узла, реплик, PostgreSQL, API и длительная высокая нагрузка. Для CPU и диска порог составляет 85 % в течение 10 минут, для RAM — 90 % в течение 5 минут. Оповещения видны в Prometheus, внешняя доставка отключена.
4. Для отчёта сохраните снимки дашборда и правил с реальными результатами. Завершите проброс портов через Ctrl+C.

Prometheus хранит до 12 часов истории с целевым ограничением 512 МБ. У Grafana и Prometheus временные тома `emptyDir`. Замена пода удалит локальную историю или изменения интерфейса. Конфигурация и дашборд восстановятся из файлов, пароль сохранится в Secret. Для применения изменений файлов повторите запуск `install.sh`.
