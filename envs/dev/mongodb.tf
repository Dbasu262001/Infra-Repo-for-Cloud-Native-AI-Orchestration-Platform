# ── MongoDB via Azure Cosmos DB (Serverless / Free Tier) ───────────────────
# We use Cosmos DB for MongoDB as it is natively managed by Azure,
# fits the "minimum cost" requirement, and doesn't require external 
# API keys like MongoDB Atlas does for Terraform automation.

resource "random_integer" "db_suffix" {
  min = 1000
  max = 9999
}

resource "azurerm_cosmosdb_account" "mongodb" {
  name                = "dev-mongodb-${random_integer.db_suffix.result}"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev_rg.name
  offer_type          = "Standard"
  kind                = "MongoDB"
  mongo_server_version = "4.2"

  # Enable free tier to minimize costs
  free_tier_enabled             = true
  public_network_access_enabled = true
  network_acl_bypass_for_azure_services = true

  capabilities {
    name = "EnableMongo"
  }

  capabilities {
    name = "EnableServerless"
  }

  consistency_policy {
    consistency_level       = "BoundedStaleness"
    max_interval_in_seconds = 300
    max_staleness_prefix    = 100000
  }

  geo_location {
    location          = var.location
    failover_priority = 0
  }
}

resource "azurerm_cosmosdb_mongo_database" "backend_db" {
  name                = "ai_agent_db"
  resource_group_name = azurerm_resource_group.dev_rg.name
  account_name        = azurerm_cosmosdb_account.mongodb.name
}

# Store the MongoDB Connection String in Azure Key Vault
resource "azurerm_key_vault_secret" "mongo_uri" {
  name         = "MONGO-URI"
  value        = azurerm_cosmosdb_account.mongodb.primary_mongodb_connection_string
  key_vault_id = data.azurerm_key_vault.main_kv.id

  # Ensure the user running terraform has permission to write secrets
  depends_on = [azurerm_role_assignment.user_kv_secrets_officer]
}

# Generate and store the JWT Secret
resource "random_password" "jwt_secret" {
  length  = 32
  special = true
}

resource "azurerm_key_vault_secret" "jwt_secret" {
  name         = "JWT-SECRET"
  value        = random_password.jwt_secret.result
  key_vault_id = data.azurerm_key_vault.main_kv.id

  depends_on = [azurerm_role_assignment.user_kv_secrets_officer]
}
