# ── Public Access (Two Load Balancers + Two Public IPs) ───────────────────────
#
# Azure Standard LB constraint:
#   Two inbound rules on the SAME load balancer cannot share the same
#   backend port + protocol + VMSS NIC IP config — even across separate
#   backend pools. This applies per-LB, NOT cross-LB.
#
# Solution: two separate Load Balancers, one per public IP.
#   - app_lb      → backend public IP  → backend NodePorts (30080 / 30443)
#   - frontend_lb → frontend public IP → same NodePorts on a separate LB
#
# The same VMSS instances sit behind both LBs. NGINX ingress controller
# routes to the correct workload based on the HTTP Host header.
# ─────────────────────────────────────────────────────────────────────────────

# ── Public IPs ───────────────────────────────────────────────────────────────

resource "azurerm_public_ip" "app_pip" {
  name                = "dev-app-pip"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev_rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = "ai-backend-semrahd-dev"
}

resource "azurerm_public_ip" "frontend_pip" {
  name                = "dev-frontend-pip"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev_rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = "ai-frontend-semrahd-dev"
}

# ── Backend Load Balancer (api-backend-semrahd-dev) ──────────────────────────

resource "azurerm_lb" "app_lb" {
  name                = "dev-app-lb"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev_rg.name
  sku                 = "Standard"

  frontend_ip_configuration {
    name                 = "public-frontend"
    public_ip_address_id = azurerm_public_ip.app_pip.id
  }
}

resource "azurerm_lb_backend_address_pool" "workers_pool" {
  loadbalancer_id = azurerm_lb.app_lb.id
  name            = "worker-vmss-pool"
}

resource "azurerm_lb_probe" "http_probe" {
  loadbalancer_id = azurerm_lb.app_lb.id
  name            = "http-nodeport-probe"
  port            = 30080
  protocol        = "Tcp"
}

resource "azurerm_lb_probe" "https_probe" {
  loadbalancer_id = azurerm_lb.app_lb.id
  name            = "https-nodeport-probe"
  port            = 30443
  protocol        = "Tcp"
}

resource "azurerm_lb_rule" "backend_http_rule" {
  loadbalancer_id                = azurerm_lb.app_lb.id
  name                           = "backend-http-rule"
  protocol                       = "Tcp"
  frontend_port                  = 80
  backend_port                   = 30080
  frontend_ip_configuration_name = "public-frontend"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.workers_pool.id]
  probe_id                       = azurerm_lb_probe.http_probe.id
  disable_outbound_snat          = true
  enable_floating_ip             = false
}

resource "azurerm_lb_rule" "backend_https_rule" {
  loadbalancer_id                = azurerm_lb.app_lb.id
  name                           = "backend-https-rule"
  protocol                       = "Tcp"
  frontend_port                  = 443
  backend_port                   = 30443
  frontend_ip_configuration_name = "public-frontend"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.workers_pool.id]
  probe_id                       = azurerm_lb_probe.https_probe.id
  disable_outbound_snat          = true
  enable_floating_ip             = false
}

# Outbound via backend public IP — workers reach ACR, Azure APIs, etc.
resource "azurerm_lb_outbound_rule" "app_outbound" {
  name                    = "outbound-rule"
  loadbalancer_id         = azurerm_lb.app_lb.id
  protocol                = "All"
  backend_address_pool_id = azurerm_lb_backend_address_pool.workers_pool.id

  frontend_ip_configuration {
    name = "public-frontend"
  }
}

# ── Frontend Load Balancer (ai-frontend-semrahd-dev) ─────────────────────────
# A completely separate LB so the same VMSS NIC can serve the same NodePorts
# without hitting Azure's per-LB same-port+protocol+NIC constraint.

resource "azurerm_lb" "frontend_lb" {
  name                = "dev-frontend-lb"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev_rg.name
  sku                 = "Standard"

  frontend_ip_configuration {
    name                 = "frontend-public-frontend"
    public_ip_address_id = azurerm_public_ip.frontend_pip.id
  }
}

resource "azurerm_lb_backend_address_pool" "frontend_workers_pool" {
  loadbalancer_id = azurerm_lb.frontend_lb.id
  name            = "frontend-vmss-pool"
}

resource "azurerm_lb_probe" "frontend_http_probe" {
  loadbalancer_id = azurerm_lb.frontend_lb.id
  name            = "http-nodeport-probe"
  port            = 30082
  protocol        = "Tcp"
}

resource "azurerm_lb_probe" "frontend_https_probe" {
  loadbalancer_id = azurerm_lb.frontend_lb.id
  name            = "https-nodeport-probe"
  port            = 30445
  protocol        = "Tcp"
}

resource "azurerm_lb_rule" "frontend_http_rule" {
  loadbalancer_id                = azurerm_lb.frontend_lb.id
  name                           = "frontend-http-rule"
  protocol                       = "Tcp"
  frontend_port                  = 80
  backend_port                   = 30082
  frontend_ip_configuration_name = "frontend-public-frontend"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.frontend_workers_pool.id]
  probe_id                       = azurerm_lb_probe.frontend_http_probe.id
  disable_outbound_snat          = true
  enable_floating_ip             = false
}

resource "azurerm_lb_rule" "frontend_https_rule" {
  loadbalancer_id                = azurerm_lb.frontend_lb.id
  name                           = "frontend-https-rule"
  protocol                       = "Tcp"
  frontend_port                  = 443
  backend_port                   = 30445
  frontend_ip_configuration_name = "frontend-public-frontend"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.frontend_workers_pool.id]
  probe_id                       = azurerm_lb_probe.frontend_https_probe.id
  disable_outbound_snat          = true
  enable_floating_ip             = false
}

# Outbound via frontend public IP.
resource "azurerm_lb_outbound_rule" "frontend_outbound" {
  name                    = "frontend-outbound-rule"
  loadbalancer_id         = azurerm_lb.frontend_lb.id
  protocol                = "All"
  backend_address_pool_id = azurerm_lb_backend_address_pool.frontend_workers_pool.id

  frontend_ip_configuration {
    name = "frontend-public-frontend"
  }
}
