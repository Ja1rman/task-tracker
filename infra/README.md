# Локальный кластер «Потока»

Для демонстрации на двух отдельных машинах используйте [профиль K3s в двух локальных ВМ](vms/README.md). Ниже описан облегчённый вариант с kind.

Terraform создаёт один кластер kind через встроенный ресурс `terraform_data` и скрипт `scripts/cluster-lifecycle.sh`. Внешние провайдеры Terraform не нужны. В [kind.yaml](kind.yaml) заданы два узла, каждый в своём контейнере Docker. `potok-control-plane` обслуживает Kubernetes API, на `potok-worker` планируются поды приложения. Оба узла разделяют ресурсы хоста.

## Проверка без кластера

Запускайте команды из корня проекта. Подойдёт Terraform от 1.4 или совместимый OpenTofu. Для OpenTofu замените `terraform` на `tofu`.

```sh
terraform -chdir=infra fmt -check
terraform -chdir=infra init -backend=false -input=false
terraform -chdir=infra validate
kubectl kustomize deploy/app
./scripts/cluster-deploy.sh --render 1.0.0
```

Команда с `--render` выводит итоговый YAML с тегами двух образов и значением `APP_VERSION`. Она не требует Docker и доступа к кластеру.

## Создание и первый релиз

Для следующего этапа нужны Bash, локальный Docker с Unix-сокетом, kind, kubectl со встроенным Kustomize, jq и OpenSSL. При первом запуске могут загружаться базовые образы и зависимости сборки. Образы приложения остаются в локальном Docker и внутри kind.

```sh
terraform -chdir=infra init
terraform -chdir=infra plan
terraform -chdir=infra apply

kubectl --kubeconfig infra/kubeconfig --context kind-potok get nodes -o wide
./scripts/cluster-deploy.sh 1.0.0
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n potok get pods,svc,pvc
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n potok port-forward svc/frontend 8080:8080
```

После запуска проброса откройте [Поток](http://127.0.0.1:8080/) и [версию API](http://127.0.0.1:8080/api/version). Команда проброса работает до Ctrl+C. При замене пода повторите её. Для мониторинга используйте [отдельную инструкцию](../deploy/monitoring/README.md).

Terraform хранит состояние в каталоге `infra`. Скрипт создаёт отдельные `infra/kubeconfig` и `infra/kubeconfig.id`, проверяет ID контейнера control-plane и адрес API на 127.0.0.1. Глобальный kubeconfig сохраняется без изменений. Для CI задайте `POTOK_KUBECONFIG` равным абсолютному пути к этому файлу `kubeconfig` в постоянном каталоге на машине shell-runner. Файл `kubeconfig.id` оставьте рядом. Доверяйте доступ к Docker и кластеру только защищённым заданиям. Не публикуйте файлы доступа и состояние Terraform.

## Обновление и данные

Запускайте `./scripts/cluster-deploy.sh 2.0.0` после изменения кода, каждый раз с новым тегом. В CI используйте идентификатор коммита. Скрипт собирает образы, загружает их через `kind load`, применяет манифесты и ожидает готовности PostgreSQL, фронтенда и API. Затем проверяет ответ `GET /api/version` через NGINX с помощью прокси Kubernetes API. Несовпадение тега или тайм-аут завершает задание с ошибкой.

Для каждого Deployment заданы две реплики. С настройками `maxUnavailable: 0` и `maxSurge: 1` новая реплика проходит проверку готовности до снятия старой. Обновления фронтенда и API могут идти параллельно, поэтому изменения интерфейсов должны сохранять совместимость.

Пароль PostgreSQL генерируется при первой установке и хранится в Secret `potok-db`. PVC `data-postgres-0` на 2 GiB переживает перезапуск пода и обновление приложения. При наличии PVC и утрате Secret скрипт останавливается до восстановления исходного пароля. Единственный worker и один экземпляр PostgreSQL ограничивают отказоустойчивость.

При сбое проверьте состояние подов и журнал API. Откат выполняйте для затронутого Deployment после проверки истории. Подставьте имя `frontend` вместо `backend`, если требуется откат интерфейса.

```sh
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n potok get pods
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n potok logs deploy/backend --tail=80
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n potok rollout history deploy/backend
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n potok rollout undo deploy/backend
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n potok rollout status deploy/backend
```

Для отката необходимы прежние образы внутри kind и совместимая схема БД. Откат Deployment не изменяет данные.

## Завершение работы

**Удаление кластера уничтожит локальную БД.** Изменение `infra/kind.yaml` вызывает замену кластера при следующем `apply`. Проверяйте план и сохраняйте нужные данные до замены или удаления.

```sh
kubectl --kubeconfig infra/kubeconfig --context kind-potok -n potok exec postgres-0 -- pg_dump -U potok -d potok -Fc > "$HOME/potok-$(date +%Y%m%d-%H%M%S).dump"
```

Проверьте резервную копию. Для удаления используйте `terraform -chdir=infra destroy`. Встроенный `terraform_data` не обнаруживает ручное удаление контейнеров за пределами Terraform.
