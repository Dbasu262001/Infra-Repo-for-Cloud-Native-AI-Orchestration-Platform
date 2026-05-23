terraform {
  backend "azurerm" {
    resource_group_name  = "main-rg"
    storage_account_name = "dharmesmainstorage123987"
    container_name       = "tfstate"
    key                  = "dev.terraform.tfstate"

  }
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}