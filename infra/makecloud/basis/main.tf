terraform {
  required_version = ">= 1.4.0"
  required_providers {
    basis = {
      source  = "terraform.rustack.ru/basis-cloud/bcc"
      version = "2.3.1"
    }
  }
}

variable "api_endpoint" {
  type        = string
  description = "HTTPS-адрес API из личного кабинета MakeCloud."
  validation {
    condition     = can(regex("^https://[^/@?#[:space:]]+(/[^?#[:space:]]*)?$", var.api_endpoint))
    error_message = "Укажи адрес API с HTTPS, без параметров запроса и данных авторизации."
  }
}

variable "basis_token" {
  type        = string
  sensitive   = true
  description = "Токен чтения API. Передавай через переменную окружения TF_VAR_basis_token."
}

provider "basis" {
  api_endpoint = var.api_endpoint
  token        = var.basis_token
  insecure     = false
}

variable "vdc_id" {
  type        = string
  description = "ID существующего ВЦОД с двумя акционными ВМ."
}

variable "k3s_version" {
  type        = string
  description = "Один и тот же тег K3s для обеих машин."
}

# Прочитать ВМ, не заказывая новых и не меняя конфигурацию акционных тарифов.
data "basis_vm" "node" {
  for_each = toset(["control", "worker"])
  vdc_id   = var.vdc_id
  name     = "potok-${each.key}"

  lifecycle {
    postcondition {
      condition     = self.power && self.cpu >= 2 && self.ram >= (each.key == "worker" ? 4 : 2)
      error_message = "Проверь питание, CPU и RAM машины potok-${each.key}."
    }
    postcondition {
      condition     = length(self.networks) == 1
      error_message = "На каждой ВМ ожидается один сетевой порт. При нескольких интерфейсах выбери частные IP вручную в варианте без API."
    }
  }
}

locals {
  addresses = { for role, vm in data.basis_vm.node : role => one(vm.networks).ip_address }
}

module "k3s" {
  source      = "../"
  k3s_version = var.k3s_version
  nodes       = local.addresses
}
