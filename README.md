# Поток

[![CI/CD](https://github.com/Ja1rman/task-tracker/actions/workflows/ci-cd.yml/badge.svg?branch=main)](https://github.com/Ja1rman/task-tracker/actions/workflows/ci-cd.yml)

Канбан-доска для небольшой команды. Перетаскивайте карточки между этапами, назначайте исполнителей и следите за сроками. В статистике видно, сколько задач открыто у каждого участника.

## Демо на сервере MakeCloud

| Открыть | Логин | Пароль |
| --- | --- | --- |
| [Доска задач](https://potok.46-17-250-57.sslip.io/) | `demo` | `potok-demo` |
| [Мониторинг Grafana](https://potok.46-17-250-57.sslip.io/monitoring) | `demo` | `potok-demo` |

Введите гостевые данные в окне браузера. Изменения на демодоске сохраняются только в вашем браузере. В Grafana доступен просмотр показателей кластера и приложения.

![Доска проекта «Запуск сайта»](docs/screenshots/board.png)

## Архитектура и выпуск версий

NGINX раздаёт интерфейс и передаёт запросы в API на Go. Общая доска хранится в PostgreSQL. [Terraform](infra/makecloud/README.md) разворачивает две ВМ и K3s в MakeCloud.

[GitHub Actions](.github/workflows/ci-cd.yml) проверяет код, PostgreSQL и интерфейс в Chromium. После push в `main` раннер собирает два Docker-образа, обновляет приложение в Kubernetes и проверяет [версию API](https://potok.46-17-250-57.sslip.io/api/version).

Prometheus собирает метрики узлов, подов и API. На снимке — дашборд Grafana при локальной проверке в kind.

![Дашборд CPU, памяти, диска и доступности реплик](docs/screenshots/kind-grafana.png)

Для локального запуска нужны Go 1.24+ и Make. Команда `make run` открывает доску на [localhost:3000](http://localhost:3000/).

[Локальный запуск](docs/local.md) · [CI/CD](docs/ci-cd.md) · [Публикация демо](deploy/public/README.md) · [Отчёт](REPORT.md)
