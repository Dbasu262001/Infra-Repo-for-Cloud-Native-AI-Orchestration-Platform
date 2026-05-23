# ── Control Plane VM ───────────────────────────────────────────────────────────
#
# Static private IP 10.0.1.10 — workers discover this address automatically
# without needing any out-of-band coordination.
#
resource "azurerm_network_interface" "cp_nic" {
  name                = "cp-nic"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev_rg.name

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.dev_k8subnet.id
    private_ip_address_allocation = "Static"
    private_ip_address            = "10.0.1.10"
  }
}

data "azurerm_image" "k8s_base" {
  name_regex          = "^k8s-base-ubuntu-2404-.*"
  resource_group_name = data.azurerm_resource_group.main.name
  sort_descending     = true
}

resource "azurerm_managed_disk" "cp_etcd_disk" {
  name                 = "cp-etcd-disk"
  location             = var.location
  resource_group_name  = azurerm_resource_group.dev_rg.name
  storage_account_type = "Premium_LRS"
  create_option        = "Empty"
  disk_size_gb         = 10
}

resource "azurerm_virtual_machine_data_disk_attachment" "cp_etcd_attach" {
  managed_disk_id    = azurerm_managed_disk.cp_etcd_disk.id
  virtual_machine_id = azurerm_linux_virtual_machine.cp.id
  lun                = "0"
  caching            = "ReadWrite"
}

resource "azurerm_linux_virtual_machine" "cp" {
  name                  = "cp-vm-1"
  resource_group_name   = azurerm_resource_group.dev_rg.name
  location              = var.location
  size                  = "Standard_D2as_v4"
  admin_username        = "dharmes_cp"
  network_interface_ids = [azurerm_network_interface.cp_nic.id]

  admin_ssh_key {
    username   = "dharmes_cp"
    public_key = file("~/.ssh/id_rsa.pub")
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
    disk_size_gb         = 50
  }

  source_image_id = data.azurerm_image.k8s_base.id

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.cp_identity.id]
  }


  # ── Control Plane cloud-init ──────────────────────────────────────────────
  # This script runs once on first boot and fully automates:
  #   1. OS hardening (swap off, kernel modules, sysctl)
  #   2. containerd installation and SystemdCgroup configuration
  #   3. kubeadm / kubelet / kubectl installation
  #   4. kubeadm init with a pre-set bootstrap token (so workers can auto-join)
  #   5. Calico CNI installation
  #   6. Metrics Server installation
  #   7. Kubernetes Cluster Autoscaler deployment (Azure provider, VMSS)
  # All output is logged to /var/log/k8s-cp-init.log
  custom_data = base64encode(templatefile("${path.module}/scripts/control_plane_init.sh", {
    kubeadm_token         = var.kubeadm_token
    cp_identity_client_id = azurerm_user_assigned_identity.cp_identity.client_id
    key_vault_name        = data.azurerm_key_vault.main_kv.name
    autoscaler_yaml_content = templatefile("${path.module}/scripts/cluster-autoscaler.yml", {
      vmss_name            = "dev-worker-vmss"
      subscription_id      = data.azurerm_subscription.current.subscription_id
      tenant_id            = data.azurerm_subscription.current.tenant_id
      resource_group       = var.dev_resource_group
      autoscaler_client_id = azurerm_user_assigned_identity.k8s_autoscaler.client_id
    })
  }))
}
