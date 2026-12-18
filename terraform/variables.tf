# ---------- Proxmox ----------
variable "proxmox_node" {
  description = "Proxmox node name (as shown in the web UI tree, e.g. 'pve')"
  type        = string
  default     = "pve"
}

variable "proxmox_ssh_address" {
  description = "IP/hostname Terraform uses to SSH into the Proxmox node"
  type        = string
  default     = "192.168.1.250"
}

variable "vm_datastores" {
  description = "Storages for VM disks + cloud-init drives. Nodes are spread round-robin per role (master-01 -> [0], master-02 -> [1], ...), so each etcd member gets its own disk."
  type        = list(string)
  default     = ["disk-sdb", "disk-sdc", "disk-sdd"]
}

variable "image_datastore" {
  description = "Storage (with 'ISO image' content enabled) for the downloaded cloud image"
  type        = string
  default     = "local"
}

variable "ubuntu_image_url" {
  description = "Ubuntu cloud image (24.04 LTS 'noble' by default)"
  type        = string
  default     = "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
}

# ---------- Network ----------
variable "bridge" {
  type    = string
  default = "vmbr0"
}

variable "vlan_id" {
  description = "VLAN tag for the VMs, null for untagged"
  type        = number
  default     = null
}

variable "network_cidr" {
  description = "Subnet the VMs live in"
  type        = string
  default     = "192.168.1.0/24"
}

variable "gateway" {
  type    = string
  default = "192.168.1.1"
}

variable "dns_servers" {
  type    = list(string)
  default = ["192.168.1.1", "1.1.1.1"]
}

variable "dns_domain" {
  type    = string
  default = "zoroto.net"
}

variable "api_vip_host" {
  description = "Host number (in network_cidr) of the kube-apiserver virtual IP (kube-vip)"
  type        = number
  default     = 110
}

# ---------- Nodes ----------
variable "masters" {
  description = "Control-plane nodes: name => { vmid, ip_host }"
  type = map(object({
    vmid    = number
    ip_host = number
  }))
  default = {
    "k8s-master-01" = { vmid = 10111, ip_host = 111 }
    "k8s-master-02" = { vmid = 10112, ip_host = 112 }
    "k8s-master-03" = { vmid = 10113, ip_host = 113 }
  }
}

variable "workers" {
  description = "Worker nodes: name => { vmid, ip_host }"
  type = map(object({
    vmid    = number
    ip_host = number
  }))
  default = {
    "k8s-worker-01" = { vmid = 10121, ip_host = 121 }
    "k8s-worker-02" = { vmid = 10122, ip_host = 122 }
    "k8s-worker-03" = { vmid = 10123, ip_host = 123 }
  }
}

# Minimum that kubeadm accepts: 2 vCPU / ~1.7 GB RAM on control-plane nodes.
variable "master_cores" {
  type    = number
  default = 2
}
variable "master_memory_mb" {
  type    = number
  default = 4096
}
variable "master_disk_gb" {
  type    = number
  default = 50
}

variable "worker_cores" {
  type    = number
  default = 4
}
variable "worker_memory_mb" {
  type    = number
  default = 4096
}
variable "worker_disk_gb" {
  type    = number
  default = 50
}

# ---------- Access ----------
variable "vm_user" {
  description = "Login user created by cloud-init on every VM"
  type        = string
  default     = "ansible"
}

variable "ssh_public_key_path" {
  description = "Public key injected into the VMs (from the Ubuntu automation host)"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}
