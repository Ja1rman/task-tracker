# MakeCloud · кластер K3s на двух виртуальных машинах

Конфигурации Terraform выполняются через OpenTofu в два этапа. Сначала провайдер Basis Cloud Control 2.3.1 создаёт инфраструктуру через API MakeCloud. Затем отдельный модуль устанавливает K3s по SSH. У каждого этапа свой файл состояния. [Результаты и скриншоты](../../REPORT.md)

| Узел Ubuntu 24.04 | vCPU | RAM | SSD | Назначение |
| --- | ---: | ---: | ---: | --- |
| `potok-control` | 2 | 2 ГБ | 30 ГБ | Управление K3s, SSH и HTTPS-шлюз Caddy. Единственный публичный IPv4 |
| `potok-worker` | 2 | 4 ГБ | 60 ГБ | NGINX, Go API, PostgreSQL, Prometheus и Grafana. Только частный IPv4 |

## 1. Виртуальные машины и сеть

[Манифесты ВМ](create/main.tf) и [сетевые правила](create/network.tf) описывают 16 ресурсов действующего стенда. Это две ВМ, два сетевых порта, одна группа `soft-anti-affinity`, три профиля безопасности и восемь входящих правил. Политика группы по возможности размещает ВМ на разных физических хостах.

- `ssh_from_any_ip = true` подключает штатный профиль SSH к control. TCP 22 доступен с любого IPv4, [вход разрешён только по ключу](key-only.conf). На worker SSH доступен только с частного адреса control.
- `public_web = true` подключает к control профиль `potok-public-web` для TCP 80 и 443. В [примере параметров](create/terraform.tfvars.example) публикация по умолчанию выключена. Включайте её для [демо с HTTPS](../../deploy/public/README.md).
- Между узлами разрешены TCP 6443 к control, UDP 8472 для Flannel и TCP 10250 для метрик. Источники ограничены частными адресами узлов с маской `/32`.

Для воспроизведения скопируйте пример в `infra/makecloud/create/terraform.tfvars`. Задайте `api_endpoint`, `vdc_id` и два свободных адреса `node_ips` в сервисной сети ВЦОД KVM. Нужны DHCP и выход в интернет. Сеть не должна пересекаться с `10.42.0.0/16` и `10.43.0.0/16`.

Команды выполняются в zsh из корня проекта. [Тесты с имитацией API](create/servers.tftest.hcl) работают без аккаунта. Команда `plan` обращается к MakeCloud, а **`apply` создаёт платные ресурсы**. Перед подтверждением сверьте план.

```zsh
tofu -chdir=infra/makecloud/create init
tofu -chdir=infra/makecloud/create test
export TF_VAR_ssh_public_key="$(cat ~/.ssh/potok_makecloud.pub)"
read -rs 'TF_VAR_basis_token?Токен MakeCloud: '
echo
export TF_VAR_basis_token
tofu -chdir=infra/makecloud/create plan
tofu -chdir=infra/makecloud/create apply -parallelism=1
unset TF_VAR_basis_token TF_VAR_ssh_public_key
tofu -chdir=infra/makecloud/create output
```

## 2. Установка K3s

Дождитесь завершения cloud-init. В `~/.ssh/potok-config` подставьте значения `control_public_ip` и `nodes.worker` из вывода первого этапа. Сверьте ключи хостов через консоль провайдера и сохраните их в `known_hosts`. Закрытый ключ должен быть доступен через ssh-agent.

```sshconfig
Host potok-control potok-worker
    User ubuntu
    IdentityFile ~/.ssh/potok_makecloud
    IdentitiesOnly yes
    StrictHostKeyChecking yes
    BatchMode yes
    ForwardAgent no
Host potok-control
    HostName <control_public_ip>
Host potok-worker
    HostName <nodes.worker>
    ProxyJump potok-control
```

[Модуль Terraform](main.tf) запускает [установку](bootstrap.sh) сначала на control, затем на worker. Для связи узлов используются частные IP. Скрипт проверяет состояние `Ready` обоих узлов.

```zsh
export POTOK_SSH_CONFIG="$HOME/.ssh/potok-config"
export TF_VAR_nodes="$(tofu -chdir=infra/makecloud/create output -json nodes)"
export TF_VAR_k3s_version="v1.37.4+k3s1"
tofu -chdir=infra/makecloud init
tofu -chdir=infra/makecloud plan
tofu -chdir=infra/makecloud apply
```

Далее выполните [установку приложения и мониторинга](../../docs/deploy-makecloud.md). Храните ключи, планы и состояние вне Git. **`destroy` в `create` удаляет ВМ и диски с БД.** Во втором модуле `destroy` удаляет только записи об установке K3s, аренда продолжается.
