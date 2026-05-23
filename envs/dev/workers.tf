# ── Worker VMSS ────────────────────────────────────────────────────────────────
#
# Using a Virtual Machine Scale Set instead of individual VMs because:
#   1. Azure Monitor autoscale rules can directly scale VMSS instances
#   2. Cluster Autoscaler requires a VMSS to issue scale-in/out API calls
#   3. VMSS handles VM health/replacement automatically
#
# The managed identity is ATTACHED to the VMSS so every new instance that
# scales in inherits it automatically — no credential rotation needed.
#
resource "azurerm_linux_virtual_machine_scale_set" "workers" {
  name                = "dev-worker-vmss"
  resource_group_name = azurerm_resource_group.dev_rg.name
  location            = var.location
  sku                 = "Standard_D2as_v4"
  instances           = 1 # initial worker count
  admin_username      = "azureuser"

  # Overprovision = false is required for Cluster Autoscaler compatibility.
  # With overprovision=true Azure may spin up extra VMs temporarily, which
  # confuses the autoscaler's node count tracking.
  overprovision = false

  # Upgrade mode Manual means Azure won't auto-reimage instances.
  # The Cluster Autoscaler controls the lifecycle instead.
  upgrade_mode = "Manual"

  # Attach the managed identity so every new worker VM can authenticate
  # to Azure APIs without any stored credentials
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.k8s_autoscaler.id]
  }

  admin_ssh_key {
    username   = "azureuser"
    public_key = file("~/.ssh/id_rsa.pub")
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Premium_LRS"
    disk_size_gb         = 50
  }

  source_image_id = data.azurerm_image.k8s_base.id
  network_interface {
    name    = "worker-nic"
    primary = true

    ip_configuration {
      name                                   = "internal"
      primary                                = true
      subnet_id                              = azurerm_subnet.dev_k8subnet.id
      load_balancer_backend_address_pool_ids = [
        azurerm_lb_backend_address_pool.workers_pool.id,
        azurerm_lb_backend_address_pool.frontend_workers_pool.id,
      ]
    }

    network_security_group_id = azurerm_network_security_group.nsg.id
  }

  # ── Worker cloud-init ─────────────────────────────────────────────────────
  # Each VMSS instance runs this script automatically on first boot.
  # Since containerd, kubeadm, and kubelet are already installed in the
  # custom Packer image, this script only needs to run kubeadm join.
  #
  # ca_cert_hash is the SHA-256 of the CA public key (computed in the
  # control plane init script). Using this prevents MITM attacks during
  # the join handshake (vs --discovery-token-unsafe-skip-ca-verification).
  custom_data = base64encode(templatefile("${path.module}/scripts/worker_init.sh", {
    kubeadm_token = var.kubeadm_token
    ca_cert_hash  = var.ca_cert_hash
  }))
}

# ── Azure Monitor Autoscale ────────────────────────────────────────────────────
#
# This is a HOST-LEVEL autoscaler that directly scales the VMSS based on
# Azure VM metrics (CPU/memory as seen by the hypervisor).
#
# NOTE: This is DISABLED by default (enabled = false) because the Kubernetes
# Cluster Autoscaler (deployed in Section 9 of the CP cloud-init) is the
# preferred scaler — it is workload-aware and respects PodDisruptionBudgets.
# Enable this ONLY if you want pure VM-level autoscaling without K8s awareness.
#
# To enable: set enabled = true and remove the Cluster Autoscaler deployment.
#
resource "azurerm_monitor_autoscale_setting" "worker_autoscale" {
  name                = "dev-worker-autoscale"
  resource_group_name = azurerm_resource_group.dev_rg.name
  location            = var.location
  target_resource_id  = azurerm_linux_virtual_machine_scale_set.workers.id
  enabled             = false # managed by Cluster Autoscaler instead

  profile {
    name = "default-cpu-profile"

    capacity {
      default = 1
      minimum = 1
      maximum = 5
    }

    # Scale OUT rule — add 1 node when average CPU > 70% for 5 minutes
    rule {
      metric_trigger {
        metric_name        = "Percentage CPU"
        metric_resource_id = azurerm_linux_virtual_machine_scale_set.workers.id
        time_grain         = "PT1M"
        statistic          = "Average"
        time_window        = "PT5M"
        time_aggregation   = "Average"
        operator           = "GreaterThan"
        threshold          = 70
      }
      scale_action {
        direction = "Increase"
        type      = "ChangeCount"
        value     = "1"
        cooldown  = "PT5M" # wait 5 min before next scale-out
      }
    }

    # Scale IN rule — remove 1 node when average CPU < 30% for 10 minutes
    rule {
      metric_trigger {
        metric_name        = "Percentage CPU"
        metric_resource_id = azurerm_linux_virtual_machine_scale_set.workers.id
        time_grain         = "PT1M"
        statistic          = "Average"
        time_window        = "PT10M"
        time_aggregation   = "Average"
        operator           = "LessThan"
        threshold          = 30
      }
      scale_action {
        direction = "Decrease"
        type      = "ChangeCount"
        value     = "1"
        cooldown  = "PT10M" # wait 10 min before next scale-in
      }
    }
  }
}
