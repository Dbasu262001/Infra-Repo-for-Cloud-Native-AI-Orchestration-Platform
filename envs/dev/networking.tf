# ── Networking ─────────────────────────────────────────────────────────────────

# Dev Kubernetes subnet — state managed by dev, destroyed with dev
resource "azurerm_subnet" "dev_k8subnet" {
  name                 = "dev-k8s-subnet"
  resource_group_name  = data.azurerm_resource_group.main.name
  virtual_network_name = data.azurerm_virtual_network.main_vnet.name
  address_prefixes     = ["10.0.1.0/24"]
}

# NSG with all required Kubernetes ports
resource "azurerm_network_security_group" "nsg" {
  name                = "k8s-nsg"
  location            = azurerm_resource_group.dev_rg.location
  resource_group_name = azurerm_resource_group.dev_rg.name

  # Kubernetes API server — accessible only from within the VNet (workers, ADO agent, VPN peers)
  # External kubectl access must go through the VPN — never expose 6443 to the public internet.
  security_rule {
    name                       = "K8s-API"
    priority                   = 1001
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "6443"
    source_address_prefix      = "10.0.0.0/20"
    destination_address_prefix = "*"
  }

  # etcd — only within the k8s subnet
  security_rule {
    name                       = "etcd"
    priority                   = 1002
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "2379-2380"
    source_address_prefix      = "10.0.1.0/24"
    destination_address_prefix = "*"
  }

  # kubelet API — used by control plane and kubectl logs/exec
  security_rule {
    name                       = "Kubelet"
    priority                   = 1003
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "10250"
    source_address_prefix      = "10.0.1.0/24"
    destination_address_prefix = "*"
  }

  # kube-proxy health check
  security_rule {
    name                       = "KubeProxy"
    priority                   = 1004
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "10256"
    source_address_prefix      = "10.0.1.0/24"
    destination_address_prefix = "*"
  }

  # NodePort range — exposed services accessible from VPN
  security_rule {
    name                       = "NodePort"
    priority                   = 1005
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "30000-32767"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }

  # SSH — only from VPN/private subnet, never from public internet
  security_rule {
    name                       = "SSH"
    priority                   = 1006
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = "10.0.0.0/20"
    destination_address_prefix = "*"
  }

  # Calico VXLAN overlay networking between pods
  security_rule {
    name                       = "Calico-VXLAN"
    priority                   = 1007
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Udp"
    source_port_range          = "*"
    destination_port_range     = "4789"
    source_address_prefix      = "10.0.1.0/24"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "nsg_assoc" {
  subnet_id                 = azurerm_subnet.dev_k8subnet.id
  network_security_group_id = azurerm_network_security_group.nsg.id
}
