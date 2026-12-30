terraform {
  required_version = ">= 1.4.0"
  required_providers {
    basis = {
      source  = "terraform.rustack.ru/basis-cloud/bcc"
      version = "2.3.1"
    }
  }
}

provider "basis" {
  api_endpoint = var.api_endpoint
  token        = var.basis_token
  insecure     = false
}

locals {
  # Полные конфигурации из двух карточек MakeCloud. Цену назначает провайдер.
  nodes = {
    control = { cpu = 2, ram = 2, ssd = 30 }
    worker  = { cpu = 2, ram = 4, ssd = 60 }
  }
}

data "basis_template" "ubuntu" {
  vdc_id = var.vdc_id
  name   = var.ubuntu_template
}

data "basis_storage_profile" "ssd" {
  vdc_id = var.vdc_id
  name   = var.ssd_profile
  lifecycle {
    postcondition {
      condition     = self.enabled
      error_message = "Выбранный профиль SSD не включён в ВЦОД."
    }
  }
}

resource "basis_affinity_group" "cluster" {
  count  = var.use_placement_group ? 1 : 0
  name   = "potok-k3s"
  policy = "soft-anti-affinity"
  vdc_id = var.vdc_id
}

resource "basis_vm" "node" {
  for_each        = local.nodes
  vdc_id          = var.vdc_id
  name            = "potok-${each.key}"
  cpu             = each.value.cpu
  ram             = each.value.ram
  power           = true
  floating        = each.key == "control"
  template_id     = data.basis_template.ubuntu.id
  platform        = var.platform_id
  affinity_groups = var.use_placement_group ? basis_affinity_group.cluster[*].id : null

  system_disk {
    size               = each.value.ssd
    storage_profile_id = data.basis_storage_profile.ssd.id
  }

  networks {
    id = basis_port.node[each.key].id
  }

  user_data = join("\n", ["#cloud-config", yamlencode({
    hostname          = "potok-${each.key}"
    preserve_hostname = false
    manage_etc_hosts  = true
    disable_root      = true
    ssh_pwauth        = false
    write_files = [{
      path        = "/etc/ssh/sshd_config.d/00-potok-key-only.conf"
      owner       = "root:root"
      permissions = "0644"
      content     = file("${path.module}/../key-only.conf")
    }]
    runcmd = [
      ["sh", "-ec", "if systemctl is-active --quiet ssh.service; then /usr/sbin/sshd -t && systemctl reload ssh.service; fi"]
    ]
    users = [{
      name                = "ubuntu"
      shell               = "/bin/bash"
      lock_passwd         = true
      sudo                = "ALL=(ALL) NOPASSWD:ALL"
      ssh_authorized_keys = [trimspace(var.ssh_public_key)]
    }]
  })])

  # Образ применяет cloud-init только при создании. На существующей ВМ
  # изменение user_data не обновляет sshd и не должно затрагивать диски.
  lifecycle {
    ignore_changes = [user_data]
  }
}

output "control_public_ip" {
  description = "Внешний IPv4 для подключения по SSH с Mac."
  value       = basis_vm.node["control"].floating_ip
}

output "nodes" {
  description = "Частные IPv4, в формате входа модуля K3s в родительской папке."
  value       = { for role, port in basis_port.node : role => port.ip_address }
}

output "configuration" {
  description = "Запрашиваемые CPU, память и SSD. Terraform не проверяет тариф."
  value       = local.nodes
}
