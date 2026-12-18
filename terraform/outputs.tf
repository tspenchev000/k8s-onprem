output "api_vip" {
  value = local.api_vip
}

output "nodes" {
  value = { for name, n in local.nodes : name => "${n.ip} (vmid ${n.vmid}, ${n.role})" }
}
