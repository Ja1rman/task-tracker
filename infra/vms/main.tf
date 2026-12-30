terraform {
  required_version = ">= 1.4.0"
}

locals {
  k3s_version = "v1.34.3+k3s1"
}

resource "terraform_data" "vms" {
  triggers_replace = [local.k3s_version, filesha256("${path.module}/install-k3s.sh")]

  provisioner "local-exec" {
    working_dir = path.module
    command     = "bash lifecycle.sh create"
    environment = {
      K3S_VERSION = local.k3s_version
    }
  }

  provisioner "local-exec" {
    when        = destroy
    working_dir = path.module
    command     = "bash lifecycle.sh destroy"
  }
}

output "kubeconfig" {
  value      = abspath("${path.module}/kubeconfig")
  depends_on = [terraform_data.vms]
}
