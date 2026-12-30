terraform {
  required_version = ">= 1.4.0"
}

# Встроенный ресурс Terraform. Внешние провайдеры не требуются.
resource "terraform_data" "potok" {
  triggers_replace = filesha256("${path.module}/kind.yaml")

  provisioner "local-exec" {
    working_dir = path.module
    command     = "bash ../scripts/cluster-lifecycle.sh create"
  }

  provisioner "local-exec" {
    when        = destroy
    working_dir = path.module
    command     = "bash ../scripts/cluster-lifecycle.sh destroy"
  }
}

output "kubeconfig" {
  description = "Файл доступа только к локальному кластеру проекта."
  value       = abspath("${path.module}/kubeconfig")
  depends_on  = [terraform_data.potok]
}
