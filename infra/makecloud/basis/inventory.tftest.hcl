# Для теста провайдер подменён, адреса вымышленные. Только plan.
mock_provider "basis" {
  override_data {
    target = data.basis_vm.node["control"]
    values = {
      power    = true
      cpu      = 2
      ram      = 2
      networks = [{ id = "c1", ip_address = "10.80.0.10" }]
    }
  }
  override_data {
    target = data.basis_vm.node["worker"]
    values = {
      power    = true
      cpu      = 2
      ram      = 4
      networks = [{ id = "w1", ip_address = "10.80.0.11" }]
    }
  }
}

variables {
  api_endpoint = "https://api.example.invalid"
  basis_token  = "local-test-only"
  vdc_id       = "00000000-0000-0000-0000-000000000000"
  k3s_version  = "v1.34.3+k3s1"
}

run "promo_nodes" {
  command = plan
  assert {
    condition     = local.addresses.control == "10.80.0.10" && local.addresses.worker == "10.80.0.11"
    error_message = "Проверь получение двух адресов из networks."
  }
}

run "reject_small_worker" {
  command = plan
  override_data {
    target = data.basis_vm.node["worker"]
    values = {
      power    = true
      cpu      = 2
      ram      = 2
      networks = [{ id = "w1", ip_address = "10.80.0.11" }]
    }
  }
  expect_failures = [data.basis_vm.node["worker"]]
}
