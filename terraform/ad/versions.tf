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

# Credentials come from the environment, as in the cluster's configuration (../versions.tf).
provider "proxmox" {
  ssh {
    agent = false
    node {
      name    = var.proxmox_node
      address = var.proxmox_ssh_address
    }
  }
}
