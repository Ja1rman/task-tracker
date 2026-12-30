# K3s в двух локальных ВМ

Профиль `vms` использует Terraform и локальный Multipass. Обе машины работают на одном компьютере с отдельными ядрами Linux, IP-адресами и дисками. Это позволяет наблюдать разные показатели узлов в Grafana.

| ВМ Ubuntu 24.04 | Роль | vCPU | RAM | Диск |
| --- | --- | ---: | ---: | ---: |
| `potok-control` | K3s server, Kubernetes API | 2 | 2 ГиБ | 16 ГиБ |
| `potok-worker` | K3s agent, приложение, БД и мониторинг | 2 | 3 ГиБ | 16 ГиБ |

Рабочие поды планируются на worker. На control-plane действует ограничение `NoSchedule`, а у node-exporter есть разрешение на размещение на обоих узлах. Сервисы приложения имеют тип ClusterIP. Рабочий компьютер должен видеть частный адрес control-plane, назначенный Multipass. Для демонстрации используйте сеть Multipass по умолчанию без внешнего моста.

## До запуска

Нужны Terraform от 1.4 или совместимый OpenTofu, Bash, Multipass, локальный Docker, kubectl с Kustomize, jq и OpenSSL. Поддерживаются amd64 и arm64. Команды приведены для корня репозитория. При использовании OpenTofu замените `terraform` на `tofu`.

Для проверки файлов без ВМ и кластера достаточно следующих команд.

```sh
terraform -chdir=infra/vms fmt -check
terraform -chdir=infra/vms init -backend=false -input=false
terraform -chdir=infra/vms validate
POTOK_PROFILE=vms ./scripts/cluster-deploy.sh --render 1.0.0
```

## Создание стенда и установка

На этом этапе нужен интернет для загрузки Ubuntu, K3s и зависимостей контейнеров. Версия K3s задана в [main.tf](main.tf). [Установщик](install-k3s.sh) получает бинарный файл и контрольные суммы из официального релиза `k3s-io/k3s` и проверяет SHA-256 перед установкой в systemd. Пароль для подключения worker передаётся по локальному каналу Multipass. Файлы `.owner`, `kubeconfig` и состояние Terraform должны оставаться на машине владельца.

```sh
terraform -chdir=infra/vms init
terraform -chdir=infra/vms plan
terraform -chdir=infra/vms apply
multipass list
kubectl --kubeconfig infra/vms/kubeconfig get nodes -o wide

POTOK_PROFILE=vms ./scripts/cluster-deploy.sh 1.0.0
POTOK_PROFILE=vms ./deploy/monitoring/install.sh
kubectl --kubeconfig infra/vms/kubeconfig -n potok get pods,svc,pvc -o wide
kubectl --kubeconfig infra/vms/kubeconfig -n potok port-forward svc/frontend 8080:8080
```

Откройте [приложение](http://127.0.0.1:8080/) и [версию API](http://127.0.0.1:8080/api/version). Проброс порта завершится по Ctrl+C или при замене пода. Для просмотра [мониторинга](../../deploy/monitoring/README.md) замените во всех командах `kubectl` параметры `--kubeconfig infra/kubeconfig --context kind-potok` на `--kubeconfig infra/vms/kubeconfig`.

## Обновление из CI

На этой же машине укажите для доверенного shell-runner переменные `POTOK_PROFILE=vms` и `POTOK_VM_OWNER_FILE` с абсолютным путём к `infra/vms/.owner` в постоянном каталоге Terraform. Runner должен иметь доступ к этим ВМ, Docker и право записи в каталог рядом с `.owner`. Скрипт сверяет идентификаторы обеих ВМ и получает актуальный kubeconfig от проверенного control-plane. Глобальный контекст kubectl не меняется.

Команда `./scripts/cluster-deploy.sh "$GITHUB_SHA"` собирает оба образа под архитектуру worker, передаёт их на обе ВМ и импортирует в containerd. Дальше используется тот же процесс [обновления и проверки версии](../README.md#обновление-и-данные), что у kind. Не запускайте две установки одновременно.

## Обслуживание

Если узлы не готовы, проверьте состояние обеих ВМ через `multipass list` и журналы службы на нужном узле, например `multipass exec potok-worker -- sudo journalctl -u k3s -n 50`. После остановки ВМ запустите их через `multipass start potok-control potok-worker`. В адресе подключения worker используется IP control-plane на момент создания кластера.

**Удаление или замена ВМ уничтожит локальную БД.** Изменение версии K3s или файла установки вызывает замену стенда при следующем `apply`. Сначала сделайте резервную копию по [инструкции](../README.md#завершение-работы), подставив kubeconfig профиля ВМ. Для полного удаления используйте `terraform -chdir=infra/vms destroy`. Проверка владельца требует работающих ВМ. Если первое создание прервалось и Terraform не сохранил рабочий ресурс, проверьте список машин и только для очистки такого незавершённого стенда выполните `bash infra/vms/lifecycle.sh destroy`. Скрипт удаляет только именованные ВМ после сверки их идентификаторов с `.owner`.
