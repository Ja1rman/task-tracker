# Локальный запуск «Потока»

Все команды выполняйте в корне репозитория. Нужны Make и Bash. Выберите один из двух режимов запуска.

## С файлом данных

Установите Go 1.24 или новее и выполните `make run`. При первой сборке Go загрузит модуль `github.com/lib/pq`, если его нет в кеше.

Откройте [localhost:3000](http://localhost:3000/). Если порт занят, запустите `make run PORT=3001`. Для остановки нажмите Ctrl+C.

При первом запуске появятся 12 [примеров задач](../backend/seed.json). Перенесите карточку в другую колонку и обновите страницу. Изменения сохраняются в `backend/data/board.json`.

## С PostgreSQL в Docker Compose

Для этого режима нужны Docker с Compose и OpenSSL.

```sh
make up
docker compose ps
```

Откройте [доску](http://localhost:8080/) и [версию API](http://localhost:8080/api/version). Команда `make down` остановит контейнеры и сохранит том PostgreSQL. Для повторного запуска с этим томом сохраните созданный файл `.env`.

Локальный файл и база в Docker независимы. Изменения между ними не переносятся.

## Проверки

| Команда | Что проверяет | Что установить |
| --- | --- | --- |
| `make test` | [HTTP API](../backend/README.md), гонки данных, синтаксис JavaScript | Go 1.24+, компилятор C, Node.js 22.7+ |
| `make check-infra` | Terraform, Compose, GitHub Actions, манифесты Kubernetes и мониторинг | Terraform 1.4+ или OpenTofu, Docker Compose, ShellCheck, Python 3, jq, yq v4 (Mike Farah), kubectl с Kustomize |
| `make check` | Обе проверки выше без запуска кластера и контейнеров | Инструменты из обеих строк |
| `make test-db` | Операции с задачами и одновременную запись во временной БД | Go, Docker, OpenSSL. Предварительно выполните `docker pull postgres:17-alpine` |

Для проверки интерфейса и деморежима в браузере нужны Go, Node.js и npm.

```sh
npm ci --prefix scripts --ignore-scripts
scripts/node_modules/.bin/playwright-core install chromium
make test-ui
```

Вместо установки Chromium можно задать `CHROME_PATH` с путём к исполняемому файлу Chrome.
