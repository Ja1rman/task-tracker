# Локальный K3s в Multipass

Для проверки на двух отдельных ВМ [Terraform](main.tf) создаёт на одном компьютере два узла Ubuntu 24.04. Управляющий узел получает 2 vCPU и 2 ГиБ RAM, рабочий узел — 2 vCPU и 3 ГиБ RAM. На каждом узле диск 16 ГиБ. [Основной стенд в MakeCloud](../makecloud/README.md)

Нужны OpenTofu или Terraform от 1.4, Multipass, локальный Docker, Bash, kubectl с Kustomize, jq и OpenSSL. Для загрузки Ubuntu, [K3s](install-k3s.sh) и образов нужен интернет. Выполните из корня проекта.

```sh
tofu -chdir=infra/vms init
tofu -chdir=infra/vms plan
tofu -chdir=infra/vms apply
export POTOK_PROFILE=vms
kubectl --kubeconfig infra/vms/kubeconfig get nodes -o wide
./scripts/cluster-deploy.sh 2.0.0
./deploy/monitoring/install.sh
kubectl --kubeconfig infra/vms/kubeconfig -n potok port-forward svc/frontend 8080:8080
```

Откройте [доску](http://127.0.0.1:8080/). Ctrl+C завершает проброс порта. Для [мониторинга](../../deploy/monitoring/README.md) используйте тот же `--kubeconfig infra/vms/kubeconfig`.

**Замена или удаление ВМ уничтожит локальную БД.** Сохраните данные до изменения версии K3s, сценария установки или запуска `tofu -chdir=infra/vms destroy`. Для проверки владельца обе ВМ должны работать.
