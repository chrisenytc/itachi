# =============================================================================
# Regional edge — outputs
# =============================================================================

output "app_target_group_arn" {
  description = "Application target group. Attach the application Auto Scaling group."
  value       = aws_lb_target_group.app.arn
}

output "boundary_worker_target_group_arn" {
  description = "Ingress worker target group. Attach the application Auto Scaling group, not the payment group."
  value       = aws_lb_target_group.boundary_worker.arn
}

output "boundary_api_target_group_arn" {
  description = "Controller API target group. Null where this Region has no controllers."
  value       = one(aws_lb_target_group.boundary_api[*].arn)
}

output "boundary_cluster_target_group_arn" {
  description = "Worker-facing controller target group. Null where this Region has no controllers."
  value       = one(aws_lb_target_group.boundary_cluster[*].arn)
}

output "app_dns_name" {
  description = "Application load balancer DNS name. Point the public proxy at this."
  value       = aws_lb.app.dns_name
}

output "app_zone_id" {
  description = "Hosted zone id of the application load balancer, for an alias record."
  value       = aws_lb.app.zone_id
}

output "boundary_dns_name" {
  description = "Public Boundary load balancer DNS name."
  value       = aws_lb.boundary.dns_name
}

output "boundary_zone_id" {
  description = "Hosted zone id of the public Boundary load balancer."
  value       = aws_lb.boundary.zone_id
}

output "boundary_cluster_dns_name" {
  description = "Internal Boundary cluster load balancer. Null where this Region has no controllers."
  value       = one(aws_lb.boundary_cluster[*].dns_name)
}

output "boundary_cluster_zone_id" {
  description = "Hosted zone id of the internal Boundary load balancer."
  value       = one(aws_lb.boundary_cluster[*].zone_id)
}
