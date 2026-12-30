# Поток

[![CI/CD](https://github.com/Ja1rman/task-tracker/actions/workflows/ci-cd.yml/badge.svg?branch=main)](https://github.com/Ja1rman/task-tracker/actions/workflows/ci-cd.yml)

Канбан-доска для небольшой команды. Перетаскивайте карточки между колонками, назначайте исполнителей и задавайте сроки. В разделе «Статистика» можно сравнить нагрузку участников и открыть задачи каждого из них.

![Доска «Запуск сайта» с задачами от планирования до завершения](docs/screenshots/board.png)

## Быстрый старт

Понадобятся Go 1.24+ и Make. Выполните команду в корне проекта.

```sh
make run
```

Откройте [localhost:3000](http://localhost:3000/). При первом запуске появятся 12 примеров задач. Изменения сохраняются в `backend/data/board.json`. Для этого режима Docker не нужен.

`make check` запускает тесты API, проверяет синтаксис JavaScript и конфигурацию инфраструктуры. В [руководстве по локальному запуску](docs/local.md) перечислены зависимости для проверок и команды Docker Compose.

## Архитектура и CI/CD

- **NGINX** раздаёт интерфейс на HTML, CSS и JavaScript и передаёт запросы `/api/*` в [API на Go](backend/README.md).
- **PostgreSQL 17** хранит общую доску и задачи. В Kubernetes обе реплики API работают с одной базой.
- [**GitHub Actions**](.github/workflows/ci-cd.yml) запускает проверки при каждом push в `main`. После успешных проверок раннер автоматически обновляет приложение в кластере K3s в MakeCloud.

[Настройка CI/CD](docs/ci-cd.md) · [Инфраструктура MakeCloud](infra/makecloud/README.md) · [Отчёт со скриншотами](REPORT.md)

## Мониторинг

Prometheus собирает метрики узлов, Kubernetes и API. На снимке Grafana для **локального кластера kind** видны загрузка CPU, использование памяти и диска, доступность реплик и ответы API.

![Дашборд Grafana с метриками двух узлов локального кластера kind](docs/screenshots/kind-grafana.png)
