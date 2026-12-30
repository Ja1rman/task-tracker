# Поток · отчёт о развёртывании

[Репозиторий](https://github.com/Ja1rman/task-tracker) · [Открыть доску](https://46.17.250.57/) · [Открыть Grafana](https://46.17.250.57/monitoring) · [Гостевой вход](README.md)

## 1. Архитектура приложения

В рабочем режиме NGINX отдаёт интерфейс и передаёт запросы в [API на Go](backend/README.md). Обе реплики API читают и записывают задачи в общую базу PostgreSQL. База работает в StatefulSet с постоянным томом на 2 ГиБ.

```mermaid
flowchart LR
    A["Браузер"] --> B["NGINX · 2 реплики"]
    B -->|HTTP /api| C["Go API · 2 реплики"]
    C --> D[("PostgreSQL 17")]
    D --- E["Том данных · 2 ГиБ"]
```

[Публичное демо](deploy/public) работает через Caddy. Посетитель получает 12 примеров и меняет их в браузере. Запись в рабочую БД через гостевой вход закрыта.

## 2. Исходный код и контейнеры

В Git хранятся [интерфейс](frontend), [серверная часть](backend), [конфигурация Terraform](infra/makecloud), [манифесты Kubernetes](deploy/app) и [пайплайн](.github/workflows/ci-cd.yml). Для frontend и backend GitHub Actions собирает отдельные Docker-образы. PostgreSQL использует образ `postgres:17-alpine`.

## 3. Kubernetes в MakeCloud

[Первый модуль Terraform](infra/makecloud/create/main.tf) создал две ВМ Ubuntu 24.04, сетевые порты, группу размещения и [правила доступа](infra/makecloud/create/network.tf). [Второй модуль](infra/makecloud/main.tf) установил K3s. Оба модуля выполнены через OpenTofu.

| ВМ | vCPU | RAM | SSD | Роль |
| --- | ---: | ---: | ---: | --- |
| `potok-control` | 2 | 2 ГБ | 30 ГБ | Управление кластером и вход по HTTPS |
| `potok-worker` | 2 | 4 ГБ | 60 ГБ | Приложение, PostgreSQL, Prometheus и Grafana |

![Две виртуальные машины проекта в MakeCloud](docs/screenshots/makecloud-servers.jpg)

В панели MakeCloud обе ВМ отмечены как акционные. Частные адреса на снимке скрыты. Публичный IP есть только у `potok-control`. Для группы `potok-k3s` задана политика `soft-anti-affinity` — по возможности размещать машины на разных физических хостах.

Оба узла K3s в состоянии `Ready`. Из пяти подов приложения два обслуживают интерфейс, два — API и один — PostgreSQL.

```text
$ kubectl get nodes
NAME            STATUS   ROLES           AGE   VERSION
potok-control   Ready    control-plane   8h    v1.37.4+k3s1
potok-worker    Ready    worker          8h    v1.37.4+k3s1

$ kubectl -n potok get deploy,sts
NAME                       READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/backend    2/2     2            2           8h
deployment.apps/frontend   2/2     2            2           8h

NAME                        READY   AGE
statefulset.apps/postgres   1/1     8h
```

## 4. Автоматический выпуск через GitHub Actions

Пример изменения функциональности — [коммит с деморежимом](https://github.com/Ja1rman/task-tracker/commit/124f1162e7991b832c3439965f547b7e00a4616b). После push в `main` [пайплайн](https://github.com/Ja1rman/task-tracker/actions/runs/52750260213) собрал образы и обновил приложение без ручной правки кластера.

На снимке показан [запуск № 5](https://github.com/Ja1rman/task-tracker/actions/runs/52755532090) после перехода на HTTPS по IP. За **3 мин 20 с** прошли четыре этапа.

[![GitHub Actions, коммит 7013069 в main. Все четыре задания завершились успешно](docs/screenshots/actions-run.jpg)](https://github.com/Ja1rman/task-tracker/actions/runs/52755532090)

1. Раннер проверил код, инфраструктуру, работу с PostgreSQL и интерфейс в Chrome.
2. Docker собрал два образа с общим тегом из SHA коммита, номера запуска и попытки.
3. [Deploy to MakeCloud](https://github.com/Ja1rman/task-tracker/actions/runs/52755532090/job/163284235271) передал образы на worker и поочерёдно заменил реплики через RollingUpdate.
4. [Check public demo](https://github.com/Ja1rman/task-tracker/actions/runs/52755532090/job/163284518741) проверил версию, изоляцию гостевых данных и все 10 панелей Grafana.

**Проверка выпуска № 5.** Тег в журнале GitHub Actions совпал с тегами обоих Deployment и [версией API](https://46.17.250.57/api/version). После следующего push по этой ссылке будет видна новая версия. [Как сверить тег](docs/ci-cd.md)

<details>
<summary>Журнал деплоя, образы в K3s и ответ API</summary>

```text
Imported both Potok images 701306991aad59b4cc79c7b3ff82cbf294f83317-52755532090-1
deployment "backend" successfully rolled out
deployment "frontend" successfully rolled out
MakeCloud: NGINX, API, PostgreSQL OK (701306991aad59b4cc79c7b3ff82cbf294f83317-52755532090-1)

NAME       READY   IMAGE
backend    2       localhost/potok-backend:701306991aad59b4cc79c7b3ff82cbf294f83317-52755532090-1
frontend   2       localhost/potok-frontend:701306991aad59b4cc79c7b3ff82cbf294f83317-52755532090-1

GET /api/version
{"version":"701306991aad59b4cc79c7b3ff82cbf294f83317-52755532090-1"}
```

</details>

**Сохранность данных.** При [отдельной проверке обновления с 1.0.0 до 2.0.0](docs/makecloud-checks.txt) задача № 14 сохранилась, идентификатор тома PostgreSQL остался прежним.

<details>
<summary>Что изменилось в версии 2.0.0 на примере локальной доски</summary>

| 1.0.0 · Статистика по задачам | 2.0.0 · Добавилась нагрузка по исполнителям |
| --- | --- |
| ![Три группы показателей](docs/screenshots/stats-v1.png) | ![Появился раздел «Нагрузка команды»](docs/screenshots/stats.png) |

</details>

## 5. Мониторинг и оповещения

[Prometheus](deploy/monitoring/prometheus.yml) опрашивает источники каждые 30 секунд. Верхний ряд [дашборда Grafana](https://46.17.250.57/monitoring) показывает готовность узлов и состояние подов. Средний ряд показывает загрузку CPU, использование памяти и диска на каждой ВМ. Нижний ряд — доступность реплик, ответы API и задачи по статусам.

[![Grafana в MakeCloud. Два узла K3s, ресурсы каждой ВМ и метрики приложения](docs/screenshots/cloud-grafana.png)](https://46.17.250.57/monitoring)

Настроено [9 правил оповещения](deploy/monitoring/rules.yml). Например, Prometheus фиксирует загрузку CPU выше 85 % в течение 10 минут. Внешняя рассылка отключена.

**Проверка отказа в локальном кластере kind.** Число реплик API уменьшили с двух до нуля. Через две минуты правило `PotokBackendUnavailable` перешло в `firing`. После восстановления обеих реплик оно вернулось в `inactive`.

![Prometheus фиксирует недоступность API в локальном кластере kind](docs/screenshots/kind-alert-firing.png)
