data "azurerm_container_registry" "acr" {
  name                = var.acr_name
  resource_group_name = data.azurerm_resource_group.main.name
}

# This resource runs a local script to automatically create the Kubernetes
# imagePullSecret for the ACR inside the cluster over SSH.
# This prevents us from having to recreate the Control Plane VM to update cloud-init.
resource "null_resource" "create_acr_secret" {
  # Re-run this if the ACR password changes or the Control Plane is recreated
  triggers = {
    acr_id = data.azurerm_container_registry.acr.id
    cp_id  = azurerm_linux_virtual_machine.cp.id
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<EOT
      # Use SSH to securely execute the kubectl command on the Control Plane VM
      ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i ~/.ssh/id_rsa dharmes_cp@${azurerm_network_interface.cp_nic.private_ip_address} "
        # Wait up to 3 minutes for kubeconfig to exist (in case of fresh provision)
        for i in {1..36}; do
          if [ -f /home/dharmes_cp/.kube/config ]; then break; fi
          sleep 5
        done
        
        # Wait for the API server to actually be responding
        for i in {1..30}; do
          if kubectl get nodes >/dev/null 2>&1; then break; fi
          echo 'Waiting for API server...'
          sleep 5
        done
        
        # Create or update the secret
        kubectl create secret docker-registry acr-secret \
          --docker-server=${data.azurerm_container_registry.acr.login_server} \
          --docker-username=${data.azurerm_container_registry.acr.admin_username} \
          --docker-password=${data.azurerm_container_registry.acr.admin_password} \
          --dry-run=client -o yaml | kubectl apply -f -
      "
    EOT
  }
}
