terraform {
  required_version = ">= 1.6"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.126"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# Credentials are NOT stored here. They come from environment variables
# (see scripts/proxmox.env.example):
#   PROXMOX_VE_ENDPOINT, PROXMOX_VE_USERNAME, PROXMOX_VE_PASSWORD, PROXMOX_VE_INSECURE
#   PROXMOX_VE_SSH_USERNAME, PROXMOX_VE_SSH_PASSWORD  (SSH is needed to import the cloud image disk)
provider "proxmox" {
  ssh {
    agent = false
    node {
      name    = var.proxmox_node
      address = var.proxmox_ssh_address
    }
  }
}
