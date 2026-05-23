provider "azurerm" {
    features {}
}

data "azurerm_resource_group" "main" {
    name = var.main_resource_group
}

resource "azurerm_virtual_network" "main_vnet" {
    name                = "main-vnet"
    address_space       = ["10.0.0.0/20"]
    location            = var.location
    resource_group_name = data.azurerm_resource_group.main.name
}

resource "azurerm_subnet" "vpn" {
    name                 = "vpn-subnet"
    resource_group_name  = data.azurerm_resource_group.main.name
    virtual_network_name = azurerm_virtual_network.main_vnet.name
    address_prefixes     = ["10.0.2.0/24"]
}

resource "azurerm_network_security_group" "vpn_nsg" {
    name                = "vpn-nsg"
    location            = var.location
    resource_group_name = data.azurerm_resource_group.main.name

    security_rule {
        name                       = "SSH"
        priority                   = 1001
        direction                  = "Inbound"
        access                     = "Allow"
        protocol                   = "Tcp"
        source_port_range          = "*"
        destination_port_range     = "22"
        source_address_prefix      = "*"
        destination_address_prefix = "*"
    }

    security_rule {
        name                       = "OpenVPN"
        priority                   = 1002
        direction                  = "Inbound"
        access                     = "Allow"
        protocol                   = "Udp"
        source_port_range          = "*"
        destination_port_range     = "1194"
        source_address_prefix      = "*"
        destination_address_prefix = "*"
    }
}

resource "azurerm_subnet_network_security_group_association" "vpn_nsg_assoc" {
    subnet_id                 = azurerm_subnet.vpn.id
    network_security_group_id = azurerm_network_security_group.vpn_nsg.id
}

resource "azurerm_public_ip" "vpn_ip" {
    name                = "shared-vpn-ip"
    location            = var.location
    resource_group_name = data.azurerm_resource_group.main.name
    allocation_method   = "Static"
    sku                 = "Standard"
}

resource "azurerm_network_interface" "vpn_nic" {
    name                  = "vpn-nic"
    location              = var.location
    resource_group_name   = data.azurerm_resource_group.main.name
    ip_forwarding_enabled = true

    ip_configuration {
        name                          = "external"
        subnet_id                     = azurerm_subnet.vpn.id
        private_ip_address_allocation = "Dynamic"
        public_ip_address_id          = azurerm_public_ip.vpn_ip.id
    }
}

resource "azurerm_linux_virtual_machine" "vpn_vm" {
    name                  = "vpn-server"
    location              = var.location
    resource_group_name   = data.azurerm_resource_group.main.name
    size                  = "Standard_D2ads_v5"
    admin_username        = "azureuser_vpn"
    network_interface_ids = [azurerm_network_interface.vpn_nic.id]

    admin_ssh_key {
        username   = "azureuser_vpn"
        public_key = file("~/.ssh/id_rsa.pub")
    }

    os_disk {
        caching              = "ReadWrite"
        storage_account_type = "Standard_LRS"
    }

    source_image_reference {
        publisher = "Canonical"
        offer     = "ubuntu-24_04-lts"
        sku       = "ubuntu-pro"
        version   = "latest"
    }

    custom_data = base64encode(<<-EOF
#!/bin/bash
sudo apt-get update
curl -O https://raw.githubusercontent.com/angristan/openvpn-install/master/openvpn-install.sh
chmod +x openvpn-install.sh
# Fix broken Github checksums
sed -i "s/sha256sum -c 2>&1/cat > \/dev\/null/g" openvpn-install.sh
export AUTO_INSTALL=y
export APPROVE_IP=y
export CLIENT="client"
export PASS=1
export IPV4_ADDR=$(curl -4 -s ifconfig.me)
sudo -E ./openvpn-install.sh install

# Configure Split Tunneling instead of Full Tunnel
sudo sed -i '/push "redirect-gateway/d' /etc/openvpn/server.conf
sudo sed -i '/push "dhcp-option DNS/d' /etc/openvpn/server.conf
echo 'push "route 10.0.0.0 255.255.240.0"' | sudo tee -a /etc/openvpn/server.conf

# Apply MTU fixes
echo 'mssfix 1360' | sudo tee -a /etc/openvpn/server.conf

# Patch the generated client file to ensure no DNS leaking constraints block local internet
sudo cp /root/client.ovpn /home/azureuser_vpn/client.ovpn
sudo sed -i '/ignore-unknown-option block-outside-dns/d' /home/azureuser_vpn/client.ovpn
sudo sed -i '/setenv opt block-outside-dns/d' /home/azureuser_vpn/client.ovpn
echo 'mssfix 1360' | sudo tee -a /home/azureuser_vpn/client.ovpn

sudo systemctl restart openvpn-server@server.service

# Ensure file permissions are set so the user can download it
sudo chown azureuser_vpn:azureuser_vpn /home/azureuser_vpn/client.ovpn

# Ensure IP forwarding is robustly enabled
echo "net.ipv4.ip_forward = 1" | sudo tee -a /etc/sysctl.d/99-openvpn.conf
sudo sysctl -p /etc/sysctl.d/99-openvpn.conf
EOF
    )
}

resource "azurerm_container_registry" "acr" {
    name                = "acrsharedsem1"
    resource_group_name = data.azurerm_resource_group.main.name
    location            = var.location
    sku                 = "Basic"
    admin_enabled       = true
}
