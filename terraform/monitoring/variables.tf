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

variable "monitor_vm" {
  description = "Monitoring VM. The disk must be larger than prometheus_retention_size in group_vars/all.yml."
  type = object({
    name      = string
    vmid      = number
    ip_host   = number
    cores     = number
    memory_mb = number
    disk_gb   = number
  })
  default = { name = "monitor-01", vmid = 10156, ip_host = 156, cores = 2, memory_mb = 4096, disk_gb = 40 }
}
