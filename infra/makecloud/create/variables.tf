variable "api_endpoint" {
  type        = string
  description = "HTTPS-адрес API из кабинета MakeCloud."
  validation {
    condition     = can(regex("^https://[^/@?#[:space:]]+(/[^?#[:space:]]*)?$", var.api_endpoint))
    error_message = "Укажи адрес API с HTTPS без токена и параметров запроса."
  }
}

variable "basis_token" {
  type        = string
  sensitive   = true
  description = "Токен API с правами на создание ВМ и сетевых ресурсов. Передавай через TF_VAR_basis_token."
  validation {
    condition     = length(trimspace(var.basis_token)) > 0
    error_message = "Нужен токен API."
  }
}

variable "vdc_id" {
  type        = string
  description = "Идентификатор существующего ВЦОД KVM, в котором будет создана пара серверов."
  validation {
    condition     = length(trimspace(var.vdc_id)) > 0
    error_message = "Укажи ID своего ВЦОД."
  }
}

variable "ssh_from_any_ip" {
  type        = bool
  description = "Подключить штатный профиль для TCP 22 из интернета только к управляющей ВМ."
  default     = true
  nullable    = false
}

variable "ssh_profile" {
  type        = string
  description = "Название встроенного профиля MakeCloud, разрешающего только входящий TCP 22."
  default     = "Разрешить SSH"
}

variable "public_web" {
  type        = bool
  description = "Создать профиль potok-public-web и открыть только TCP 80 и 443 на control. Включай после настройки HTTPS и защиты доступа."
  default     = false
  nullable    = false
}

variable "admin_ipv4" {
  type        = string
  description = "Адрес для ограниченного режима ssh_from_any_ip = false."
  default     = null
  validation {
    condition = var.admin_ipv4 == null ? true : (
      try(cidrhost("${var.admin_ipv4}/32", 0) == var.admin_ipv4, false) &&
      can(cidrnetmask("${var.admin_ipv4}/32")) &&
      !can(regex("^(0|10|127|22[4-9]|2[3-5][0-9]|169\\.254|172\\.(1[6-9]|2[0-9]|3[01])|192\\.168|100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7]))\\.", var.admin_ipv4))
    )
    error_message = "Для SSH нужен одиночный внешний IPv4. Нельзя указывать 0.0.0.0, подсеть или адрес локальной сети."
  }
}

variable "ssh_public_key" {
  type        = string
  description = "Содержимое публичного файла .pub для SSH на обе ВМ."
  validation {
    condition     = can(regex("^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/]{64,}={0,2}( [^\r\n]+)?$", trimspace(var.ssh_public_key)))
    error_message = "Укажи одну строку публичного ключа OpenSSH из файла .pub."
  }
}

variable "ubuntu_template" {
  type        = string
  default     = "Ubuntu 24.04"
  description = "Точное имя образа Ubuntu с cloud-init из каталога ВЦОД."
}

variable "ssd_profile" {
  type        = string
  default     = "SSD"
  description = "Имя профиля системного диска SSD в выбранном ВЦОД."
}

variable "egress_profile" {
  type        = string
  default     = "По-умолчанию"
  description = "Существующий профиль ВЦОД, разрешающий только исходящие соединения."
}

variable "platform_id" {
  type        = string
  default     = null
  description = "Идентификатор платформы процессора из тарифа выбранного ВЦОД."
}

variable "use_placement_group" {
  type        = bool
  default     = true
  description = "Создать общую группу soft-anti-affinity, если это поддерживает выбранный ВЦОД."
}

variable "node_ips" {
  type        = object({ control = string, worker = string })
  description = "Два свободных IPv4 сервисной сети. По умолчанию хосты с номерами 10 и 11."
  default     = null
  validation {
    condition = var.node_ips == null ? true : (
      var.node_ips.control != var.node_ips.worker && alltrue([
        for ip in values(var.node_ips) : can(cidrnetmask("${ip}/32"))
      ])
    )
    error_message = "Укажи разные IPv4 узлов."
  }
}
