# The first group has the same names and defaults as ../variables.tf.
# deploy.sh also passes ../terraform.tfvars, so overrides there apply here too.
variable "proxmox_node" {
  type    = string
  default = "pve"
}
variable "proxmox_ssh_address" {
  type    = string
  default = "192.168.1.250"
}
variable "vm_datastores" {
  type    = list(string)
  default = ["disk-sdb", "disk-sdc", "disk-sdd"]
}
variable "image_datastore" {
  type    = string
  default = "local"
}
variable "bridge" {
  type    = string
  default = "vmbr0"
}
variable "vlan_id" {
  type    = number
  default = 509
}
variable "network_cidr" {
  type    = string
  default = "192.168.9.0/24"
}
variable "gateway" {
  type    = string
  default = "192.168.9.1"
}
variable "dns_servers" {
  type    = list(string)
  default = ["192.168.9.5"]
}
variable "vm_user" {
  type    = string
  default = "ansible"
}
variable "ssh_public_key_path" {
  type    = string
  default = "~/.ssh/id_ed25519.pub"
}

variable "ad_vms" {
  description = "Identity VMs: name => { group (Ansible inventory group), vmid, ip_host, cores, memory_mb, disk_gb }"
  type = map(object({
    group     = string
    vmid      = number
    ip_host   = number
    cores     = number
    memory_mb = number
    disk_gb   = number
  }))
  # Vault runs on all three. In name order, so each one is on its own datastore.
  default = {
    "dc-01"       = { group = "ad_dc", vmid = 10151, ip_host = 151, cores = 2, memory_mb = 3072, disk_gb = 20 }
    "keycloak-01" = { group = "keycloak", vmid = 10152, ip_host = 152, cores = 2, memory_mb = 4096, disk_gb = 20 }
    "keycloak-02" = { group = "keycloak", vmid = 10153, ip_host = 153, cores = 2, memory_mb = 4096, disk_gb = 20 }
  }
}
