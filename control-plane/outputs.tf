output "ssh_servers_target_id" {
  description = "Boundary target for control plane SSH."
  value       = boundary_target.ssh_servers.id
}

output "ssh_clients_target_id" {
  description = "Boundary target for application and payment SSH."
  value       = boundary_target.ssh_clients.id
}

output "internal_ui_target_id" {
  description = "Boundary target for the internal UI proxy on port 8088."
  value       = boundary_target.internal_ui.id
}
