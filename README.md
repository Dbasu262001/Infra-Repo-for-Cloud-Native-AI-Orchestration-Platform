# Azure Infrastructure Implementation

This repository contains the Terraform configurations for developing cloud infrastructures. 
The overall architecture spans multiple environments (`dev`, `staging`, `prod`) while connecting them through a master central network structure.

## Architecture

This codebase is split up strictly into separated logical boundaries that prevent environment collisions while keeping core infrastructure costs to a minimum.

### 1. Main Shared Infrastructure (`envs/main`)
- Contains the core Virtual Network (`main-vnet`) that handles traffic across all environments.
- Manages the single base VPN Gateway (`Basic` SKU) saving significant architectural costs. It ties directly to a master `GatewaySubnet`, mitigating Microsoft Azure deployment limitations (i.e. only one GatewaySubnet allows presence per Virtual Network).
- Hosts the shared Azure Container Registry (`acrsharedsem1`) bridging container workloads without registry duplication penalties.

### 2. Isolated Environments (`envs/dev`, `envs/staging`, `envs/prod`)
- Maintains individual resource segregation by placing components inside distinct Resource Groups.
- While Virtual Network sharing occurs, **subnets are physically managed** by the isolated environment itself (e.g., `dev-k8s-subnet` exists in the `dev` state). Destructive terraform actions (`terraform destroy`) scoped to `dev` will independently strip developer subnets, Network Security Groups, and compute operations from the core `main-vnet` cleanly!

## Getting Started

Because the child environments rely upon the Shared Infrastructure, provisioning requires sequence ordering:

### Step 1: Base Initialization
Log into Azure and manually verify or create the State Tracker Resource Group `main-rg`.

Navigate to the global main implementation and execute Terraform tracking setup:
```bash
cd envs/main
terraform init
terraform apply
```

### Step 2: Environment Instantiation
When core networks, VPN, and container stores complete setup, move into standard operations.
```bash
cd envs/dev
terraform init
terraform apply
```

## Destroy Considerations

Removing standard environments like `envs/dev` (`terraform destroy`) will safely extract component subnets, route ties, VMs, and NSGs from Azure because state tracking maps network additions strictly to the environment state rather than the master Core Network state!