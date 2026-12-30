# Поток · трекер задач

[![CI/CD](https://github.com/Ja1rman/task-tracker/actions/workflows/ci-cd.yml/badge.svg?branch=main)](https://github.com/Ja1rman/task-tracker/actions/workflows/ci-cd.yml)
[Отчёт со скриншотами](REPORT.md) · [Доска задач](https://46.17.250.57/) · [Grafana](https://46.17.250.57/monitoring) · [Версия API](https://46.17.250.57/api/version)

**Для входа на доску и в Grafana** введите логин `demo` и пароль `potok-demo`.

На доске можно создать задачу, назначить исполнителя и перенести карточку на следующий этап. В деморежиме изменения сохраняются только в вашем браузере. В Grafana доступны реальные метрики кластера в режиме просмотра.

## Что выполнено по заданию

| Требование | Реализация | Где проверить |
| --- | --- | --- |
| Архитектура | NGINX отдаёт интерфейс на JavaScript и направляет запросы в Go API. Общие задачи хранятся в PostgreSQL 17. | [Frontend](frontend) · [Backend и API](backend) · [БД](deploy/app/postgres.yaml) |
| Git и контейнеризация | В репозитории хранятся код, два Dockerfile и манифесты Kubernetes. | [NGINX](frontend/Dockerfile) · [Go](backend/Dockerfile) · [Kubernetes](deploy/app) |
| Terraform и Kubernetes | OpenTofu по конфигурации Terraform создаёт две ВМ в MakeCloud и устанавливает K3s. | [Инфраструктура](infra/makecloud) · [Оба узла Ready](REPORT.md#3-kubernetes-в-makecloud) |
| CI/CD и версии | Каждый push в `main` запускает тесты, сборку, обновление двух сервисов и проверку демо в браузере. | [Workflow](.github/workflows/ci-cd.yml) · [Пример выпуска](REPORT.md#4-автоматический-выпуск-через-github-actions) |
| Мониторинг и алерты | Prometheus собирает метрики кластера и обеих ВМ. В Grafana видны CPU, RAM, диск и доступность реплик. Настроено 9 оповещений. | [Дашборд](https://46.17.250.57/monitoring) · [Правила](deploy/monitoring/rules.yml) |

| [Доска задач](https://46.17.250.57/) | [Мониторинг кластера](https://46.17.250.57/monitoring) |
| --- | --- |
| ![Канбан-доска «Запуск сайта»](docs/screenshots/board.png) | ![Grafana с метриками двух узлов](docs/screenshots/cloud-grafana.png) |

**В отчёте** — [конфигурация ВМ в MakeCloud](REPORT.md#3-kubernetes-в-makecloud), [запуск CI/CD и проверка версии](REPORT.md#4-автоматический-выпуск-через-github-actions), [срабатывание алерта](REPORT.md#5-мониторинг-и-оповещения).

## Как запустить

[Локально](docs/local.md) · [Создать кластер](infra/makecloud/README.md) · [Установить приложение](docs/deploy-makecloud.md) · [Настроить CI/CD](docs/ci-cd.md)
