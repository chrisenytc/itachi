# =============================================================================
# Regional security groups — outputs
# =============================================================================

output "alb_security_group_id" {
  description = "Application load balancer."
  value       = aws_security_group.alb.id
}

output "boundary_nlb_security_group_id" {
  description = "Public Boundary network load balancer."
  value       = aws_security_group.boundary_nlb.id
}

output "boundary_cluster_nlb_security_group_id" {
  description = "Internal Boundary cluster load balancer. Null where this Region does not run controllers."
  value       = one(aws_security_group.boundary_cluster[*].id)
}

output "server_security_group_id" {
  description = "Control plane instances."
  value       = aws_security_group.servers.id
}

output "app_security_group_id" {
  description = "Application clients, Traefik, and Boundary ingress workers."
  value       = aws_security_group.app.id
}

output "payment_security_group_id" {
  description = "Payment-rail clients. No public listener and no database path."
  value       = aws_security_group.payment.id
}

output "database_security_group_id" {
  description = "Aurora. Null in the Region that does not run the writer."
  value       = aws_security_group.database.id
}
