terraform {
  required_version = ">= 1.4.0"
}

# Два существующих сервера. Для плана не нужны облачные API, SSH или плагины.
variable "nodes" {
  description = "Частные IPv4 машин potok-control и potok-worker из панели MakeCloud."
  type = object({
    control = string
    worker  = string
  })
  validation {
    condition = var.nodes.control != var.nodes.worker && alltrue([
      for ip in values(var.nodes) :
      can(cidrnetmask("${ip}/32")) &&
      can(regex("^(10\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|192\\.168\\.)", ip)) &&
      !can(regex("^10\\.(42|43)\\.", ip))
    ])
    error_message = "Нужны два разных частных IPv4 за пределами подсетей K3s 10.42.0.0/16 и 10.43.0.0/16."
  }
}

variable "k3s_version" {
  type        = string
  description = "Точная версия K3s для обеих машин, включая суффикс +k3sN."
  validation {
    condition     = can(regex("^v1\\.[0-9]+\\.[0-9]+\\+k3s[0-9]+$", var.k3s_version))
    error_message = "Укажи тег релиза формата v1.X.Y+k3sN."
  }
}

locals {
  settings = {
    CONTROL_IP  = var.nodes.control
    WORKER_IP   = var.nodes.worker
    K3S_VERSION = var.k3s_version
  }
  scripts = [for file in ["bootstrap.sh", "node.sh", "enforce-key-only.sh", "key-only.conf"] : filesha256("${path.module}/${file}")]
}

resource "terraform_data" "control" {
  triggers_replace = [local.settings, local.scripts]

  provisioner "local-exec" {
    working_dir = path.module
    environment = local.settings
    command     = "bash bootstrap.sh control"
  }
}

resource "terraform_data" "worker" {
  triggers_replace = [terraform_data.control.id, local.settings, local.scripts]

  provisioner "local-exec" {
    working_dir = path.module
    environment = local.settings
    command     = "bash bootstrap.sh worker"
  }
}
