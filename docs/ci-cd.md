# Выпуск приложения в MakeCloud

[Успешный запуск GitHub Actions № 52755532090](https://github.com/Ja1rman/task-tracker/actions/runs/52755532090) · [Файл workflow](../.github/workflows/ci-cd.yml) · [Все запуски](https://github.com/Ja1rman/task-tracker/actions/workflows/ci-cd.yml)

После изменения `main` GitHub Actions обновляет приложение в работающем кластере K3s. Виртуальные машины и том PostgreSQL сохраняются. Для pull request в `main` выполняются первые два этапа.

| Этап в GitHub Actions | Что происходит |
| --- | --- |
| Tests and infrastructure | [Тесты](../Makefile) проверяют Go, JavaScript, PostgreSQL и интерфейс в Chrome. [Проверка инфраструктуры](../scripts/check-infra.sh) охватывает Terraform, Kubernetes и сценарии Bash. |
| Build Linux images | Docker собирает frontend и backend для `linux/amd64`. Для выпуска из `main` оба образа передаются в одном архиве с контрольной суммой SHA-256. |
| Deploy to MakeCloud | Раннер сверяет архив и текущий коммит `main`. Worker [импортирует образы](../deploy/ci/import-images.py) в containerd. Control [обновляет обе реплики каждого сервиса](../deploy/ci/release.sh) через RollingUpdate и проверяет версию и чтение доски через NGINX. |
| Check public demo | [Браузерный тест](../scripts/check-public.cjs) с отдельного раннера проверяет HTTPS, версию, изоляцию гостевой доски и ответы 10 панелей Grafana. |

При сбое обновления или внутренней проверки [release.sh](../deploy/ci/release.sh) пытается вернуть предыдущие ревизии. Ошибка внешнего теста помечает запуск как неуспешный без автоматического отката.

## Как повторить выпуск

1. Отправьте изменения в `main` или выберите **Actions → CI/CD → Run workflow** для `main`. Деплой разрешён только в `Ja1rman/task-tracker`.
2. В задании **Deploy to MakeCloud** найдите итоговый тег `<SHA>-<run_id>-<run_attempt>`. Сравните его с [версией API](https://46.17.250.57/api/version) до следующего выпуска. [Гостевой вход](../README.md) указан в README.
3. Для повторной сборки той же ревизии, пока она последняя в `main`, выберите **Re-run all jobs**. Номер попытки изменится, и образы получат новый тег.

<details>
<summary>Настройка CI/CD для своего стенда</summary>

1. Разверните [K3s и приложение](deploy-makecloud.md), затем [публичное демо](../deploy/public/README.md). При переносе в другой репозиторий обновите условие `github.repository` и адрес в [браузерном тесте](../scripts/check-public.cjs).
2. Подготовьте вне Git отдельные пары ключей Ed25519 с именами `runner` и `relay`. Из корня проекта запустите [`./deploy/ci/install.sh`](../deploy/ci/install.sh) с путём к каталогу ключей. Скрипт создаёт на обеих ВМ пользователя `potok-ci` с ограниченными командами.
3. В GitHub создайте окружение `production` для ветки `main`. В его Secrets поместите закрытый ключ `runner` в `POTOK_DEPLOY_KEY`, IPv4 узла control в `POTOK_HOST` и содержимое созданного установщиком `control.host` в `POTOK_KNOWN_HOSTS`. Ключ `relay` нужен только для соединения control с worker.

</details>
