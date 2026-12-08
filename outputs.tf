# =============================================================================
# Outputs
# =============================================================================
# These are names and addresses an operator needs after apply. Secret values
# and key material are not outputs. The Makefile reads the Boundary target
# ids from the control-plane state, not from this one.

output "app_load_balancer_dns_primary" {
  description = "Public application load balancer in us-east-1. Point the proxy here."
  value       = module.edge_primary.app_dns_name
}

output "app_load_balancer_dns_secondary" {
  description = "Public application load balancer in us-west-2."
  value       = module.edge_secondary.app_dns_name
}

output "boundary_load_balancer_dns_primary" {
  description = "Public Boundary load balancer in us-east-1. API on 9200, workers on 9202."
  value       = module.edge_primary.boundary_dns_name
}

output "boundary_load_balancer_dns_secondary" {
  description = "Public Boundary worker load balancer in us-west-2. No controller API."
  value       = module.edge_secondary.boundary_dns_name
}

output "nat_public_ips_primary" {
  description = "All three us-east-1 egress addresses. Allow-list every one."
  value       = module.network_primary.nat_public_ips
}

output "nat_public_ips_secondary" {
  description = "All three us-west-2 egress addresses. Allow-list every one."
  value       = module.network_secondary.nat_public_ips
}

output "private_zone_id" {
  description = "Private hosted zone. The name is private_zone_name."
  value       = aws_route53_zone.internal.zone_id
}

output "boundary_database_secret_arn" {
  description = "Secrets Manager ARN of the RDS-managed master secret. The value is not in this state. Servers read it. Do not print it."
  value       = aws_rds_cluster.primary.master_user_secret[0].secret_arn
}

output "consul_server_secret_arn" {
  description = "Empty secret container. Fill it with scripts/seed-secrets.sh before expecting nodes to boot."
  value       = aws_secretsmanager_secret.consul_server.arn
}

output "raft_backup_bucket" {
  description = "Bucket that receives Consul and Vault snapshots. use1/ and usw2/ prefixes."
  value       = module.raft.id
}
