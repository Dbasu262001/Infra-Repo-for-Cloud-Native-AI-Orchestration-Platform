provider "azurerm" {
  features {}
}

# ── Data Sources ───────────────────────────────────────────────────────────────

# Subscription-level data used for Cluster Autoscaler Azure config
data "azurerm_subscription" "current" {}

# The main resource group is maintained manually.
data "azurerm_resource_group" "main" {
  name = var.main_resource_group
}

# Reference to the shared VNet from main environment
data "azurerm_virtual_network" "main_vnet" {
  name                = "main-vnet"
  resource_group_name = data.azurerm_resource_group.main.name
}

#dev resource group
resource "azurerm_resource_group" "dev_rg" {
  name     = var.dev_resource_group
  location = var.location
}
