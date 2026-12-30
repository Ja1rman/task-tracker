# Локальный Kubernetes в kind

Основной стенд проекта работает в [MakeCloud](makecloud/README.md). Для локальной проверки [Terraform](main.tf) создаёт [два узла kind](kind.yaml) в контейнерах Docker. Оба используют ресурсы одного хоста. Вариант с отдельными виртуальными машинами описан в [инструкции Multipass](vms/README.md).

Понадобятся OpenTofu или Terraform от 1.4, Docker, kind, Bash, kubectl с Kustomize, jq и OpenSSL. Запускайте из корня проекта.

```sh
tofu -chdir=infra init
tofu -chdir=infra plan
tofu -chdir=infra apply
export POTOK_PROFILE=kind
kubectl --kubeconfig infra/kubeconfig --context kind-potok get nodes
./scripts/cluster-deploy.sh 2.0.0
./deploy/monitoring/install.sh
./scripts/kind-access.sh
```

[Скрипт доступа](../scripts/kind-access.sh) открывает [доску](http://127.0.0.1:8080/), [Grafana](http://127.0.0.1:3001/d/potok) и [Prometheus](http://127.0.0.1:9090/targets). Ctrl+C закрывает только проброс портов.

**Замена или удаление кластера уничтожит локальную БД.** Сохраните нужные данные до изменения `kind.yaml` или запуска `tofu -chdir=infra destroy`.
