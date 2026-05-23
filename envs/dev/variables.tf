variable "location" {
  default     = "centralindia"
  description = "Azure region for all dev resources"
}

variable "dev_resource_group" {
  default     = "dev-rg"
  description = "Name of the dev environment resource group"
}

# staging_resource_group and prod_resource_group intentionally omitted — they are
# not used by the dev environment. Define them in envs/staging and envs/prod.

variable "main_resource_group" {
  default     = "main-rg"
  description = "Shared resource group (manually managed, never destroyed by Terraform)"
}

variable "main_storage_account" {
  default = "dharmesmainstorage123987"
}

variable "terraform_state_container" {
  default = "tfstate"
}

# ── Kubernetes Bootstrap Token ─────────────────────────────────────────────────
# Format MUST be exactly: [a-z0-9]{6}.[a-z0-9]{16}
# Example: abcdef.0123456789abcdef
#
# HOW TO GENERATE A SECURE TOKEN:
#   python3 -c "import secrets,string; \
#     chars=string.ascii_lowercase+string.digits; \
#     print(f\"{secrets.token_hex(3)[0:6]}.{''.join(secrets.choice(chars) for _ in range(16))}\")"
#
# Store this in terraform.tfvars (git-ignored) or as an Azure DevOps secret variable.
# NEVER commit the actual token value to git.
#
variable "kubeadm_token" {
  description = "Bootstrap token for kubeadm. Format: [a-z0-9]{6}.[a-z0-9]{16}. Token-TTL is 0 (never expires) so VMSS scale-out workers can auto-join at any time."
  type        = string
  sensitive   = true
  # No default — must be supplied via terraform.tfvars or -var flag
}

variable "k8s_image_name" {
  description = "Name of the Packer-built custom Kubernetes image in the dev resource group."
  type        = string
  default     = "k8s-base-ubuntu-2404-latest" # Placeholder, update as needed
}

# ── Kubernetes CA Certificate Hash ────────────────────────────────────────────
# The SHA-256 fingerprint of the Kubernetes CA public key.
# Workers use this to verify the control plane identity during kubeadm join,
# preventing man-in-the-middle attacks.
#
# HOW TO OBTAIN:
#   After the control plane boots, run:
#     openssl x509 -pubkey -noout -in /etc/kubernetes/pki/ca.crt \
#       | openssl pkey -pubin -outform der \
#       | openssl dgst -sha256 -hex | sed 's/^.* //'
#
#   Alternatively, read it from the control plane init log:
#     sudo grep CA_HASH /var/log/k8s-cp-init.log
#
# Store in terraform.tfvars (git-ignored) alongside kubeadm_token.
# NEVER commit the actual hash to git (it reveals cluster PKI details).
#
variable "ca_cert_hash" {
  description = "SHA-256 hash of the Kubernetes CA public key. Used by workers to verify the control plane during kubeadm join. Format: 64-char lowercase hex string (no sha256: prefix). Leave empty ('') on first apply before the control plane exists — update after CP boots and re-apply."
  type        = string
  sensitive   = true
  default     = ""

  validation {
    condition     = var.ca_cert_hash == "" || can(regex("^[0-9a-f]{64}$", var.ca_cert_hash))
    error_message = "ca_cert_hash must be a 64-character lowercase hex string (SHA-256), or empty string '' for initial bootstrap. After the control plane boots, run: sudo grep 'CA_HASH:' /var/log/k8s-cp-init.log"
  }
}

variable "acr_name" {
  description = "Name of the shared Azure Container Registry"
  type        = string
  default     = "acrsharedsem1"
}

# ── Azure DevOps Agent ─────────────────────────────────────────────────────────

variable "ado_org_url" {
  description = "The URL of your Azure DevOps organization (e.g., https://dev.azure.com/your-org)"
  type        = string
}

variable "ado_pat" {
  description = "Personal Access Token for the Azure DevOps self-hosted agent. Supply via terraform.tfvars (git-ignored) or TF_VAR_ado_pat environment variable. Never commit to source control."
  type        = string
  sensitive   = true
}

variable "ado_pool_name" {
  description = "Name of the Azure DevOps Agent Pool the self-hosted agent registers into"
  type        = string
  default     = "Private-K8s-Pool"
}