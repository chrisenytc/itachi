# =============================================================================
# Compute module — outputs
# =============================================================================

output "autoscaling_group_name" {
  description = "Auto Scaling group name."
  value       = aws_autoscaling_group.this.name
}

output "autoscaling_group_arn" {
  description = "Auto Scaling group ARN, used by AWS Backup selections and alarms."
  value       = aws_autoscaling_group.this.arn
}

output "launch_template_id" {
  description = "Launch template id."
  value       = aws_launch_template.this.id
}
