data "azurerm_client_config" "current" {}

data "azurerm_key_vault" "main_kv" {
  name                = "main123keyvault"
  resource_group_name = data.azurerm_resource_group.main.name
}

# Role Assignment for Control Plane to WRITE secrets
resource "azurerm_role_assignment" "cp_kv_secrets_officer" {
  scope                = data.azurerm_key_vault.main_kv.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = azurerm_user_assigned_identity.cp_identity.principal_id
}

# Role Assignment for ADO Agent to READ secrets
resource "azurerm_role_assignment" "ado_agent_kv_secrets_user" {
  scope                = data.azurerm_key_vault.main_kv.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.ado_agent_identity.principal_id
}

# Role Assignment for the User Executing Terraform to WRITE secrets
resource "azurerm_role_assignment" "user_kv_secrets_officer" {
  scope                = data.azurerm_key_vault.main_kv.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}
