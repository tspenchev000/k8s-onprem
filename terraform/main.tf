locals {
  prefix  = split("/", var.network_cidr)[1]
  api_vip = cidrhost(var.network_cidr, var.api_vip_host)

  masters = {
    for i, name in keys(var.masters) : name => {
      vmid      = var.masters[name].vmid
      ip        = cidrhost(var.network_cidr, var.masters[name].ip_host)
      datastore = var.vm_datastores[i % length(var.vm_datastores)]
      role      = "master"
      cores     = var.master_cores
      memory    = var.master_memory_mb
      disk      = var.master_disk_gb
    }
  }

  workers = {
    for i, name in keys(var.workers) : name => {
      vmid      = var.workers[name].vmid
      ip        = cidrhost(var.network_cidr, var.workers[name].ip_host)
      datastore = var.vm_datastores[i % length(var.vm_datastores)]
      role      = "worker"
      cores     = var.worker_cores
      memory    = var.worker_memory_mb
      disk      = var.worker_disk_gb
    }
  }

  nodes = merge(local.masters, local.workers)
}

# Download the Ubuntu cloud image straight onto the Proxmox node (once).
resource "proxmox_download_file" "ubuntu" {
  content_type        = "iso"
  datastore_id        = var.image_datastore
  node_name           = var.proxmox_node
  url                 = var.ubuntu_image_url
  file_name           = "k8s-ubuntu-cloudimg-amd64.img"
  overwrite           = false
  overwrite_unmanaged = true
}

resource "proxmox_virtual_environment_vm" "node" {
  for_each = local.nodes

  name        = each.key
  description = "Kubernetes ${each.value.role} - managed by Terraform (k8s-onprem)"
  node_name   = var.proxmox_node
  vm_id       = each.value.vmid
  tags        = ["k8s", each.value.role]

  on_boot       = true
  started       = true
  machine       = "q35"
  scsi_hardware = "virtio-scsi-single"

  # qemu-guest-agent is installed later by Ansible; keep disabled so Terraform
  # doesn't wait for it during creation.
  agent {
    enabled = false
  }

  cpu {
    cores = each.value.cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory
  }

  disk {
    datastore_id = each.value.datastore
    file_id      = proxmox_download_file.ubuntu.id
    interface    = "scsi0"
    size         = each.value.disk
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  network_device {
    bridge  = var.bridge
    vlan_id = var.vlan_id
    model   = "virtio"
  }

  operating_system {
    type = "l26"
  }

  serial_device {}

  initialization {
    datastore_id = each.value.datastore

    ip_config {
      ipv4 {
        address = "${each.value.ip}/${local.prefix}"
        gateway = var.gateway
      }
    }

    dns {
      servers = var.dns_servers
      domain  = var.dns_domain
    }

    user_account {
      username = var.vm_user
      keys     = [trimspace(file(pathexpand(var.ssh_public_key_path)))]
    }
  }

  lifecycle {
    # Don't recreate VMs if the upstream image is refreshed.
    ignore_changes = [disk[0].file_id]
  }
}

# Ansible inventory generated from the same data.
resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../ansible/inventory/hosts.ini"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/hosts.ini.tftpl", {
    masters = local.masters
    workers = local.workers
    vm_user = var.vm_user
    api_vip = local.api_vip
  })
}
