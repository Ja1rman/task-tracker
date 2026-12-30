# Локальные планы. Никаких запросов к MakeCloud, покупок или SSH.
mock_provider "basis" {
  mock_data "basis_vdc" {
    defaults = {
      default_network_id = "service-net"
      default_network_subnets = [{
        id       = "subnet"
        cidr     = "10.80.0.0/24"
        dhcp     = true
        gateway  = "10.80.0.1"
        start_ip = "10.80.0.10"
        end_ip   = "10.80.0.200"
        dns      = ["10.80.0.1"]
      }]
    }
  }
  mock_data "basis_template" {
    defaults = { id = "u24" }
  }
  mock_data "basis_storage_profile" {
    defaults = { id = "ssd-id", enabled = true }
  }
  mock_data "basis_firewall_template" {
    defaults = { id = "outgoing-id" }
  }
  override_data {
    target = data.basis_firewall_template.ssh[0]
    values = { id = "ssh-only", rules_count = 1 }
  }
  override_resource {
    target = basis_firewall_template.public_web[0]
    values = { id = "web-only" }
  }
  override_resource {
    target = basis_port.node["control"]
    values = { id = "control-port" }
  }
  override_resource {
    target = basis_port.node["worker"]
    values = { id = "worker-port" }
  }
}

variables {
  api_endpoint   = "https://api.example.invalid"
  vdc_id         = "00000000-0000-0000-0000-000000000000"
  basis_token    = "local-test-only"
  ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA mock"
}

run "pair_from_panel" {
  command = plan
  assert {
    condition = (
      length(basis_vm.node) == 2 &&
      basis_vm.node["control"].cpu == 2 && basis_vm.node["control"].ram == 2 &&
      one(basis_vm.node["control"].system_disk).size == 30 &&
      basis_vm.node["worker"].cpu == 2 && basis_vm.node["worker"].ram == 4 &&
      one(basis_vm.node["worker"].system_disk).size == 60 &&
      alltrue([for k, vm in basis_vm.node :
        vm.name == "potok-${k}" && vm.template_id == "u24" &&
        vm.power && one(vm.system_disk).storage_profile_id == "ssd-id" &&
        one(vm.networks).id == "${k}-port" && length(vm.affinity_groups) == 1
      ])
    )
    error_message = "Должны быть ровно две включённые ВМ Ubuntu с SSD 2/2/30 и 2/4/60."
  }
  assert {
    condition = alltrue([for k, vm in basis_vm.node : (
      startswith(vm.user_data, "#cloud-config\n") &&
      yamldecode(vm.user_data).hostname == "potok-${k}" &&
      !yamldecode(vm.user_data).ssh_pwauth && yamldecode(vm.user_data).disable_root &&
      one(yamldecode(vm.user_data).users).name == "ubuntu" &&
      one(yamldecode(vm.user_data).users).lock_passwd &&
      one(yamldecode(vm.user_data).write_files).path == "/etc/ssh/sshd_config.d/00-potok-key-only.conf" &&
      alltrue([for setting in ["AuthenticationMethods publickey", "PubkeyAuthentication yes", "PasswordAuthentication no", "KbdInteractiveAuthentication no", "PermitRootLogin no"] :
        contains(split("\n", one(yamldecode(vm.user_data).write_files).content), setting)
      ]) &&
      one(one(yamldecode(vm.user_data).users).ssh_authorized_keys) == var.ssh_public_key &&
      !strcontains(vm.user_data, var.basis_token)
    )])
    error_message = "Проверь имена, ключи и способ входа в cloud-init."
  }
  assert {
    condition = (
      basis_vm.node["control"].floating && !basis_vm.node["worker"].floating &&
      length(basis_port.node) == 2 &&
      alltrue([for p in basis_port.node : p.network_id == "service-net"]) &&
      one(basis_affinity_group.cluster).policy == "soft-anti-affinity"
    )
    error_message = "Обе ВМ должны быть в общей группе и сети. Публичный IP предусмотрен только у control."
  }
  assert {
    condition = (
      length(basis_firewall_template_rule.ingress) == 6 &&
      !contains(keys(basis_firewall_template_rule.ingress), "control-ssh") &&
      length(basis_firewall_template.public_web) == 0 &&
      length(basis_firewall_template_rule.public_web) == 0 &&
      alltrue([for p in basis_port.node : !contains(p.firewall_templates, "web-only")]) &&
      one(data.basis_firewall_template.ssh).name == "Разрешить SSH" &&
      contains(basis_port.node["control"].firewall_templates, "ssh-only") &&
      !contains(basis_port.node["worker"].firewall_templates, "ssh-only") &&
      alltrue([for p in basis_port.node : contains(p.firewall_templates, "outgoing-id")]) &&
      alltrue([for k, rule in basis_firewall_template_rule.ingress :
        rule.direction == "ingress" &&
        rule.destination_ip == (startswith(k, "control-") ? "10.80.0.11/32" : "10.80.0.10/32") &&
        rule.protocol == (endswith(k, "flannel") ? "udp" : "tcp") &&
        rule.port_range == (endswith(k, "flannel") ? "8472" : endswith(k, "kubelet") ? "10250" : endswith(k, "ssh") ? "22" : "6443")
      ])
    )
    error_message = "Проверь правила SSH, Kubernetes и Flannel."
  }
}

run "public_web_on_control_only" {
  command = plan
  variables { public_web = true }
  assert {
    condition = (
      one(basis_firewall_template.public_web).name == "potok-public-web" &&
      toset(keys(basis_firewall_template_rule.public_web)) == toset(["80", "443"]) &&
      alltrue([for port, rule in basis_firewall_template_rule.public_web :
        rule.firewall_id == "web-only" && rule.direction == "ingress" &&
        rule.protocol == "tcp" && rule.port_range == port &&
        rule.destination_ip == "0.0.0.0/0"
      ]) &&
      contains(basis_port.node["control"].firewall_templates, "web-only") &&
      contains(basis_port.node["control"].firewall_templates, "ssh-only") &&
      !contains(basis_port.node["worker"].firewall_templates, "web-only") &&
      !basis_vm.node["worker"].floating &&
      length(basis_firewall_template_rule.ingress) == 6 &&
      alltrue([for p in basis_port.node : contains(p.firewall_templates, "outgoing-id")])
    )
    error_message = "Профиль potok-public-web должен открывать только входящие TCP 80 и 443 на control."
  }
}

run "public_web_keeps_limited_ssh" {
  command = plan
  variables {
    public_web      = true
    ssh_from_any_ip = false
    admin_ipv4      = "203.0.113.12"
  }
  assert {
    condition = (
      contains(basis_port.node["control"].firewall_templates, "web-only") &&
      alltrue([for p in basis_port.node : !contains(p.firewall_templates, "ssh-only")]) &&
      !contains(basis_port.node["worker"].firewall_templates, "web-only") &&
      basis_firewall_template_rule.ingress["control-ssh"].destination_ip == "203.0.113.12/32"
    )
    error_message = "Публикация веб-сервиса не должна расширять доступ по SSH."
  }
}

run "without_affinity" {
  command = plan
  variables { use_placement_group = false }
  assert {
    condition     = length(basis_affinity_group.cluster) == 0 && length(basis_vm.node) == 2
    error_message = "Нельзя менять конфигурацию ВМ при отключении группы."
  }
}

run "limited_mode" {
  command = plan
  variables {
    ssh_from_any_ip = false
    admin_ipv4      = "203.0.113.12"
  }
  assert {
    condition = (
      length(data.basis_firewall_template.ssh) == 0 &&
      length(basis_firewall_template_rule.ingress) == 7 &&
      basis_firewall_template_rule.ingress["control-ssh"].destination_ip == "203.0.113.12/32" &&
      alltrue([for p in basis_port.node : !contains(p.firewall_templates, "ssh-only")])
    )
    error_message = "В ограниченном режиме SSH доступен только с указанного IP."
  }
}

run "reject_missing_admin_in_limited_mode" {
  command = plan
  variables { ssh_from_any_ip = false }
  expect_failures = [basis_firewall_template_rule.ingress["control-ssh"]]
}

run "reject_invalid_admin_ip" {
  command = plan
  variables { admin_ipv4 = "0.0.0.0" }
  expect_failures = [var.admin_ipv4]
}

run "reject_private_key" {
  command = plan
  variables { ssh_public_key = "-----BEGIN OPENSSH PRIVATE KEY-----" }
  expect_failures = [var.ssh_public_key]
}

run "reject_overlap" {
  command = plan
  override_data {
    target = data.basis_vdc.current
    values = {
      default_network_id = "overlap"
      default_network_subnets = [{
        id       = "subnet"
        cidr     = "10.42.1.0/24"
        dhcp     = true
        gateway  = "10.42.1.1"
        start_ip = "10.42.1.10"
        end_ip   = "10.42.1.200"
        dns      = ["10.42.1.1"]
      }]
    }
  }
  expect_failures = [data.basis_vdc.current]
}

run "reject_larger_overlapping_network" {
  command = plan
  override_data {
    target = data.basis_vdc.current
    values = {
      default_network_id = "overlap"
      default_network_subnets = [{
        id       = "subnet"
        cidr     = "10.0.0.0/8"
        dhcp     = true
        gateway  = "10.0.0.1"
        start_ip = "10.0.0.10"
        end_ip   = "10.0.0.200"
        dns      = ["10.0.0.1"]
      }]
    }
  }
  expect_failures = [data.basis_vdc.current]
}

run "existing_reserved_pair" {
  command = plan
  variables {
    node_ips    = { control = "10.80.0.25", worker = "10.80.0.24" }
    platform_id = "test-platform"
  }
  assert {
    condition = (
      basis_firewall_template_rule.ingress["control-k3s"].destination_ip == "10.80.0.24/32" &&
      basis_firewall_template_rule.ingress["worker-ssh"].destination_ip == "10.80.0.25/32" &&
      basis_port.node["worker"].ip_address == "10.80.0.24" &&
      alltrue([for vm in basis_vm.node : vm.platform == "test-platform"])
    )
    error_message = "Правила доступа, адреса портов и тарифная платформа должны соответствовать параметрам."
  }
}

run "reject_duplicate_ip" {
  command = plan
  variables {
    node_ips = { control = "10.80.0.10", worker = "10.80.0.10" }
  }
  expect_failures = [var.node_ips]
}
