output "primary_nlb_dns_name" {
  description = "The DNS name of the primary Network Load Balancer"
  value       = aws_lb.primary_ingress.dns_name
}

output "secondary_nlb_dns_name" {
  description = "The DNS name of the secondary Network Load Balancer"
  value       = aws_lb.secondary_ingress.dns_name
}

output "internal_ui_target_id" {
  description = "The Boundary Target ID for the Internal UIs proxy"
  value       = boundary_target.internal_ui.id
}

output "secure_ssh_target_id" {
  description = "The Boundary Target ID for the Secure EC2 SSH access"
  value       = boundary_target.secure_ssh.id
}
