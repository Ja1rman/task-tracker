# У ВЦОД уже есть сервисная сеть и роутер. Получаем их настройки по ID ВЦОД.
data "basis_vdc" "current" {
  id = var.vdc_id

  lifecycle {
    postcondition {
      condition = (
        self.default_network_id != "" &&
        length(self.default_network_subnets) > 0 &&
        alltrue([for subnet in self.default_network_subnets : try(
          subnet.dhcp && can(cidrnetmask(subnet.cidr)) &&
          !can(regex("^10\\.(42|43)\\.", cidrhost(subnet.cidr, 0))) &&
          alltrue([for ip in ["10.42.0.0", "10.43.0.0"] :
            cidrhost("${ip}/${split("/", subnet.cidr)[1]}", 0) != cidrhost(subnet.cidr, 0)
          ]), false
        )])
      )
      error_message = "Нужна сервисная IPv4-сеть ВЦОД с DHCP без пересечения с 10.42.0.0/16 и 10.43.0.0/16 (K3s)."
    }
  }
}

data "basis_firewall_template" "outgoing" {
  name   = var.egress_profile
  vdc_id = var.vdc_id
}

data "basis_firewall_template" "ssh" {
  count  = var.ssh_from_any_ip ? 1 : 0
  name   = var.ssh_profile
  vdc_id = var.vdc_id

  lifecycle {
    postcondition {
      condition     = self.rules_count == 1
      error_message = "Ожидается профиль с единственным правилом для входящего TCP 22."
    }
  }
}

# В штатном профиле MakeCloud также открыт 8080. Задаём точный список портов.
resource "basis_firewall_template" "public_web" {
  count  = var.public_web ? 1 : 0
  name   = "potok-public-web"
  vdc_id = var.vdc_id
}

resource "basis_firewall_template_rule" "public_web" {
  for_each       = var.public_web ? toset(["80", "443"]) : toset([])
  name           = "potok-public-web-${each.key}"
  firewall_id    = basis_firewall_template.public_web[0].id
  direction      = "ingress"
  protocol       = "tcp"
  port_range     = each.key
  destination_ip = "0.0.0.0/0"
}

resource "basis_firewall_template" "node" {
  for_each = local.nodes
  name     = "potok-${each.key}-k3s-fw"
  vdc_id   = var.vdc_id
}

resource "basis_port" "node" {
  for_each   = local.nodes
  vdc_id     = var.vdc_id
  network_id = data.basis_vdc.current.default_network_id
  # В MakeCloud изменение шаблона на незанятом порту может заблокировать шаблон.
  # Все правила создаются до привязки профилей к портам.
  depends_on = [basis_firewall_template_rule.ingress, basis_firewall_template_rule.public_web]
  ip_address = local.node_ips[each.key]
  firewall_templates = concat([
    data.basis_firewall_template.outgoing.id,
    basis_firewall_template.node[each.key].id,
  ], each.key == "control" ? local.control_profiles : [])

  lifecycle {
    precondition {
      condition = (
        cidrhost("${local.node_ips[each.key]}/${split("/", local.subnet.cidr)[1]}", 0) == cidrhost(local.subnet.cidr, 0) &&
        !contains([local.subnet.gateway, cidrhost(local.subnet.cidr, 0), cidrhost(local.subnet.cidr, -1)], local.node_ips[each.key])
      )
      error_message = "Выбери свободные адреса в сервисной подсети, исключая шлюз, адрес сети и широковещательный адрес."
    }
    postcondition {
      condition = (
        self.ip_address == local.node_ips[each.key] &&
        can(cidrnetmask("${self.ip_address}/32")) &&
        can(regex("^(10\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|192\\.168\\.)", self.ip_address))
      )
      error_message = "Порт должен получить частный IPv4 до создания правил доступа."
    }
  }
}

locals {
  control_profiles = concat(
    data.basis_firewall_template.ssh[*].id,
    basis_firewall_template.public_web[*].id,
  )
  subnet = data.basis_vdc.current.default_network_subnets[0]
  node_ips = var.node_ips != null ? var.node_ips : {
    control = cidrhost(local.subnet.cidr, 10)
    worker  = cidrhost(local.subnet.cidr, 11)
  }
  control_ip = local.node_ips.control
  worker_ip  = local.node_ips.worker
  ingress = merge({
    control-k3s     = { target = "control", from = local.worker_ip, protocol = "tcp", port = "6443" }
    control-flannel = { target = "control", from = local.worker_ip, protocol = "udp", port = "8472" }
    control-kubelet = { target = "control", from = local.worker_ip, protocol = "tcp", port = "10250" }
    worker-ssh      = { target = "worker", from = local.control_ip, protocol = "tcp", port = "22" }
    worker-flannel  = { target = "worker", from = local.control_ip, protocol = "udp", port = "8472" }
    worker-kubelet  = { target = "worker", from = local.control_ip, protocol = "tcp", port = "10250" }
    }, var.ssh_from_any_ip ? {} : {
    control-ssh = { target = "control", from = var.admin_ipv4, protocol = "tcp", port = "22" }
  })
}

resource "basis_firewall_template_rule" "ingress" {
  for_each    = local.ingress
  name        = "potok-${each.key}"
  firewall_id = basis_firewall_template.node[each.value.target].id
  direction   = "ingress"
  protocol    = each.value.protocol
  port_range  = each.value.port
  # У BCC это адрес источника при direction = ingress.
  destination_ip = format("%s/32", each.value.from)

  lifecycle {
    precondition {
      condition     = each.value.from != null
      error_message = "При ssh_from_any_ip = false укажи admin_ipv4 для SSH на control."
    }
  }
}
