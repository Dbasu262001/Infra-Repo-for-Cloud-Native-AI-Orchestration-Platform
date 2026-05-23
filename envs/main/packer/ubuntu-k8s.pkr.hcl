packer {
  required_plugins {
    azure = {
      version = ">= 1.0.0"
      source  = "github.com/hashicorp/azure"
    }
    ansible = {
      version = ">= 1.0.0"
      source  = "github.com/hashicorp/ansible"
    }
  }
}

variable "resource_group" {
  type    = string
  default = "main-rg"
}

variable "location" {
  type    = string
  default = "centralindia"
}


source "azure-arm" "k8s_base" {
  use_azure_cli_auth = true

  location = var.location

  os_type         = "Linux"
  image_publisher = "Canonical"
  image_offer     = "ubuntu-24_04-lts"
  image_sku       = "ubuntu-pro"
  image_version   = "latest"

  vm_size = "Standard_D2as_v4"

  # Managed Image output
  managed_image_resource_group_name = var.resource_group
  managed_image_name                = "k8s-base-ubuntu-2404-${formatdate("YYYYMMDDhhmmss", timestamp())}"
  
  # Optional: Shared Image Gallery can be used instead of Managed Image if you prefer

  azure_tags = {
    environment = "all"
    role        = "k8s-base"
  }
}

build {
  sources = ["source.azure-arm.k8s_base"]

  provisioner "ansible" {
    playbook_file = "./ansible/k8s-base.yml"
    user          = "packer"
    use_proxy     = false
    extra_arguments = [
      "-e", "ansible_python_interpreter=/usr/bin/python3"
    ]
  }
}
