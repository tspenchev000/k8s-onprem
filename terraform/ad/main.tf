# Three VMs for the test AD domain controller (Samba), Keycloak and Vault. Separate state from the cluster,
# so building or destroying these VMs never touches the Kubernetes nodes.
locals {
  prefix = split("/", var.network_cidr)[1]
  vms = {
    for i, name in keys(var.ad_vms) : name => merge(var.ad_vms[name], {
      ip        = cidrhost(var.network_cidr, var.ad_vms[name].ip_host)
      datastore = var.vm_datastores[i % length(var.vm_datastores)]
    })
  }
}

resource "proxmox_virtual_environment_vm" "ad" {
  for_each = local.vms

  name        = each.key
  description = "Sign-in and Vault server for Kubernetes - managed by Terraform (k8s-onprem/terraform/ad)"
  node_name   = var.proxmox_node
  vm_id       = each.value.vmid
  tags        = ["k8s-ad"]

  on_boot       = true
  started       = true
  machine       = "q35"
  scsi_hardware = "virtio-scsi-single"

  agent {
    enabled = false
  }

  cpu {
    cores = each.value.cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory_mb
  }

  disk {
    datastore_id = each.value.datastore
    # Downloaded by the cluster's Terraform (../main.tf), so it must run first.
    file_id   = "${var.image_datastore}:iso/k8s-ubuntu-cloudimg-amd64.img"
    interface = "scsi0"
    size      = each.value.disk_gb
    discard   = "on"
    iothread  = true
    ssd       = true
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
    }

    user_account {
      username = var.vm_user
      keys     = [trimspace(file(pathexpand(var.ssh_public_key_path)))]
    }
  }

  lifecycle {
    ignore_changes = [disk[0].file_id]
  }
}

resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../../ansible/inventory/ad-hosts.ini"
  file_permission = "0644"
  content = templatefile("${path.module}/ad-hosts.ini.tftpl", {
    vms     = local.vms
    vm_user = var.vm_user
  })
}

output "ad_vms" {
  value = { for name, vm in local.vms : name => "${vm.ip} (vmid ${vm.vmid})" }
}
