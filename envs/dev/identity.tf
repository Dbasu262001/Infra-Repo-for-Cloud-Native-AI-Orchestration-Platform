# ── Managed Identities ─────────────────────────────────────────────────────────
#
# All User-Assigned Managed Identities for the dev environment are defined here.
# Role assignments for each identity are co-located with the resource they govern
# (e.g., Key Vault role assignments live in key_vault.tf).
#

# Control Plane identity — used to write the kubeconfig secret to Key Vault after init
resource "azurerm_user_assigned_identity" "cp_identity" {
  name                = "cp-kv-identity"
  resource_group_name = azurerm_resource_group.dev_rg.name
  location            = var.location
}

# ADO Agent identity — used to read the kubeconfig secret from Key Vault
resource "azurerm_user_assigned_identity" "ado_agent_identity" {
  name                = "ado-agent-kv-identity"
  resource_group_name = azurerm_resource_group.dev_rg.name
  location            = var.location
}

# Cluster Autoscaler identity — used by the Cluster Autoscaler Deployment inside
# K8s to scale the Azure VMSS on our behalf. Avoids storing any credentials in
# the cluster.
resource "azurerm_user_assigned_identity" "k8s_autoscaler" {
  name                = "k8s-autoscaler-identity"
  resource_group_name = azurerm_resource_group.dev_rg.name
  location            = var.location
}

# Grant Contributor on the dev resource group so the autoscaler can
# read VMSS state and issue scale-in/out operations.
resource "azurerm_role_assignment" "autoscaler_contributor" {
  scope                = azurerm_resource_group.dev_rg.id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.k8s_autoscaler.principal_id
}
