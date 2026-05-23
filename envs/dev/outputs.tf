output "dev_resource_group" {
  value       = azurerm_resource_group.dev_rg.name
  description = "Dev environment resource group name"
}

output "cp_vm_private_ip" {
  value       = azurerm_linux_virtual_machine.cp.private_ip_address
  description = "Static private IP of the Control Plane VM (10.0.1.10). SSH here after connecting to the VPN."
}

output "worker_vmss_name" {
  value       = azurerm_linux_virtual_machine_scale_set.workers.name
  description = "Name of the worker VMSS — used by Cluster Autoscaler and Azure CLI commands"
}

output "autoscaler_identity_client_id" {
  value       = azurerm_user_assigned_identity.k8s_autoscaler.client_id
  description = "Client ID of the User-Assigned Managed Identity used by the Cluster Autoscaler"
}

output "subscription_id" {
  value       = data.azurerm_subscription.current.subscription_id
  description = "Azure Subscription ID"
}

output "backend_public_url" {
  value       = "https://${azurerm_public_ip.app_pip.fqdn}"
  description = "The Public DNS URL for the Backend API."
}

output "frontend_public_url" {
  value       = "https://${azurerm_public_ip.frontend_pip.fqdn}"
  description = "The Public DNS URL for the Frontend UI."
}
