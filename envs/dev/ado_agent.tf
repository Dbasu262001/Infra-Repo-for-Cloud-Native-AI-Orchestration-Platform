# Network Interface for the ADO Agent
resource "azurerm_network_interface" "ado_agent_nic" {
  name                = "ado-agent-nic"
  location            = azurerm_resource_group.dev_rg.location
  resource_group_name = azurerm_resource_group.dev_rg.name

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.dev_k8subnet.id # Lives in the private k8s subnet
    private_ip_address_allocation = "Dynamic"
  }
}

# The ADO Agent Virtual Machine
resource "azurerm_linux_virtual_machine" "ado_agent" {
  name                = "ado-agent-vm"
  resource_group_name = azurerm_resource_group.dev_rg.name
  location            = azurerm_resource_group.dev_rg.location
  size                = "Standard_D2as_v4" # Small, cost-effective VM
  admin_username      = "adminuser"

  network_interface_ids = [
    azurerm_network_interface.ado_agent_nic.id,
  ]

  admin_ssh_key {
    username   = "adminuser"
    public_key = file("~/.ssh/id_rsa.pub") # Adjust this if your ssh key path is different
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "0001-com-ubuntu-server-jammy"
    sku       = "22_04-lts"
    version   = "latest"
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.ado_agent_identity.id]
  }

  # Cloud-init script to install Docker, Kubectl, and the Azure DevOps Agent
  custom_data = base64encode(<<EOF
#!/bin/bash
set -e
export DEBIAN_FRONTEND=noninteractive

# 1. Install prerequisites (Docker, Kubectl)
apt-get update
apt-get install -y apt-transport-https ca-certificates curl software-properties-common wget

# Install Docker (Modern method for Ubuntu 22.04)
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
chmod a+r /etc/apt/keyrings/docker.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin
usermod -aG docker adminuser

# Install Kubectl
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl

# 2. Setup the Azure DevOps Agent
cd /home/adminuser
mkdir myagent && cd myagent
wget --retry-connrefused --waitretry=1 --read-timeout=20 --timeout=15 -t 10 https://download.agent.dev.azure.com/agent/4.272.0/vsts-agent-linux-x64-4.272.0.tar.gz
tar zxvf vsts-agent-linux-x64-4.272.0.tar.gz

# Install required .NET dependencies for the agent (must run as root, not inside sudo -u adminuser)
./bin/installdependencies.sh

# Configure the agent unattended (as adminuser — config.sh writes to the user's home)
sudo -u adminuser bash -c '
cd /home/adminuser/myagent
./config.sh --unattended \
  --url "${var.ado_org_url}" \
  --auth pat \
  --token "${var.ado_pat}" \
  --pool "${var.ado_pool_name}" \
  --agent "Private-K8s-Agent-VM" \
  --replace \
  --acceptTeeEula
'

# 3. Install and start as a service (must run as root)
cd /home/adminuser/myagent
./svc.sh install adminuser
./svc.sh start

# 4. Fetch Kubeconfig from Azure Key Vault
echo "--- Installing Azure CLI ---"
curl -sL https://aka.ms/InstallAzureCLIDeb | bash

echo "--- Logging into Azure via Managed Identity ---"
az login --identity --username "${azurerm_user_assigned_identity.ado_agent_identity.client_id}"

echo "--- Waiting for Kubeconfig to be uploaded to Key Vault by Control Plane ---"
# Loop until the secret is successfully downloaded (it might take a few minutes for the CP to generate it)
while true; do
  if az keyvault secret show --vault-name "${data.azurerm_key_vault.main_kv.name}" --name "kubeconfig" > /dev/null 2>&1; then
    echo "Secret found! Downloading..."
    mkdir -p /home/adminuser/.kube
    az keyvault secret show --vault-name "${data.azurerm_key_vault.main_kv.name}" --name "kubeconfig" --query "value" -o tsv > /home/adminuser/.kube/config
    chown -R adminuser:adminuser /home/adminuser/.kube
    chmod 600 /home/adminuser/.kube/config
    echo "Kubeconfig successfully configured!"
    break
  else
    echo "Secret not ready yet. Waiting 15 seconds..."
    sleep 15
  fi
done

EOF
  )
}
