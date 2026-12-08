# =============================================================================
# Network module — outputs
# =============================================================================
# private_subnet_ids is a list in AZ order so an Auto Scaling group spreads
# evenly. private_route_table_ids stays a map so the root module can add the
# Transit Gateway route to each table without depending on list positions.

output "vpc_id" {
  description = "VPC id."
  value       = aws_vpc.this.id
}

output "vpc_cidr_block" {
  description = "VPC CIDR. Security groups in the other Region use this as a peer."
  value       = aws_vpc.this.cidr_block
}

output "public_subnet_ids" {
  description = "Public subnet ids in the same order as var.azs. Load balancers and NAT gateways only."
  value       = [for az in var.azs : aws_subnet.public[az].id]
}

output "private_subnet_ids" {
  description = "Private subnet ids in the same order as var.azs. Instances and databases."
  value       = [for az in var.azs : aws_subnet.private[az].id]
}

output "private_route_table_ids" {
  description = "Map of AZ name to private route table id. Add the peer CIDR route here."
  value       = { for az, rt in aws_route_table.private : az => rt.id }
}

output "nat_public_ips" {
  description = "Egress addresses, one per AZ. Give all of them to any partner that allow-lists this platform. Publishing only one of them breaks the other two zones."
  value       = [for az in var.azs : aws_eip.nat[az].public_ip]
}

output "endpoint_security_group_id" {
  description = "Security group on the interface endpoints."
  value       = aws_security_group.endpoints.id
}
