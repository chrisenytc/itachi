# =============================================================================
# VPCs and the Transit Gateway
# =============================================================================
# Each Region is its own network module so a change in us-west-2 does not
# plan the us-east-1 subnets. The modules do not take each other's outputs.
# The peer CIDR is a local, which is how the NACLs can allow the other Region
# without a dependency cycle between the modules.
#
# The Transit Gateway carries only the other VPC's CIDR. There is no default
# route to the gateway. Internet egress stays on the NAT gateway in the same
# Availability Zone, so a gateway outage does not black-hole package downloads
# and a NAT outage does not black-hole Consul between Regions.
#
# Propagation is off. Static routes are readable: you can see the two CIDRs
# and nothing else. A propagated route from a future attachment would appear
# without a diff in this repository.

module "network_primary" {
  source = "./modules/network"

  name_prefix          = var.name_prefix
  name                 = "use1"
  vpc_cidr             = local.primary_cidr
  azs                  = var.primary_azs
  public_subnets       = local.primary_public_subnets
  private_subnets      = local.primary_private_subnets
  peer_cidr            = local.secondary_cidr
  flow_log_bucket_arn  = module.flow_use1.arn
  flow_log_kms_key_arn = module.kms_audit_use1.arn
}

module "network_secondary" {
  source      = "./modules/network"
  name_prefix = var.name_prefix
  providers = {
    aws = aws.west
  }

  name                 = "usw2"
  vpc_cidr             = local.secondary_cidr
  azs                  = var.secondary_azs
  public_subnets       = local.secondary_public_subnets
  private_subnets      = local.secondary_private_subnets
  peer_cidr            = local.primary_cidr
  flow_log_bucket_arn  = module.flow_usw2.arn
  flow_log_kms_key_arn = module.kms_audit_usw2.arn
}

resource "aws_ec2_transit_gateway" "primary" {
  description                     = "Private connectivity to us-west-2. Not a path to the internet."
  amazon_side_asn                 = 64512
  auto_accept_shared_attachments  = "disable"
  default_route_table_association = "enable"
  default_route_table_propagation = "disable"
  dns_support                     = "enable"
  vpn_ecmp_support                = "disable"
}

resource "aws_ec2_transit_gateway" "secondary" {
  provider                        = aws.west
  description                     = "Private connectivity to us-east-1. Not a path to the internet."
  amazon_side_asn                 = 64513
  auto_accept_shared_attachments  = "disable"
  default_route_table_association = "enable"
  default_route_table_propagation = "disable"
  dns_support                     = "enable"
  vpn_ecmp_support                = "disable"
}

resource "aws_ec2_transit_gateway_vpc_attachment" "primary" {
  subnet_ids         = module.network_primary.private_subnet_ids
  transit_gateway_id = aws_ec2_transit_gateway.primary.id
  vpc_id             = module.network_primary.vpc_id
  dns_support        = "enable"

  tags = { Name = "${var.name_prefix}-use1" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "secondary" {
  provider           = aws.west
  subnet_ids         = module.network_secondary.private_subnet_ids
  transit_gateway_id = aws_ec2_transit_gateway.secondary.id
  vpc_id             = module.network_secondary.vpc_id
  dns_support        = "enable"

  tags = { Name = "${var.name_prefix}-usw2" }
}

resource "aws_ec2_transit_gateway_peering_attachment" "regions" {
  peer_account_id         = local.account_id
  peer_region             = "us-west-2"
  peer_transit_gateway_id = aws_ec2_transit_gateway.secondary.id
  transit_gateway_id      = aws_ec2_transit_gateway.primary.id

  tags = { Name = "${var.name_prefix}-use1-usw2" }
}

resource "aws_ec2_transit_gateway_peering_attachment_accepter" "regions" {
  provider                      = aws.west
  transit_gateway_attachment_id = aws_ec2_transit_gateway_peering_attachment.regions.id

  tags = { Name = "${var.name_prefix}-use1-usw2" }
}

# Because propagation is disabled, each route table needs both the local VPC
# (so return traffic can enter it) and the peer VPC (via the peering attachment).

resource "aws_ec2_transit_gateway_route" "primary_local" {
  destination_cidr_block         = local.primary_cidr
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.primary.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway.primary.association_default_route_table_id
}

resource "aws_ec2_transit_gateway_route" "primary_to_secondary" {
  destination_cidr_block         = local.secondary_cidr
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment.regions.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway.primary.association_default_route_table_id

  depends_on = [aws_ec2_transit_gateway_peering_attachment_accepter.regions]
}

resource "aws_ec2_transit_gateway_route" "secondary_local" {
  provider                       = aws.west
  destination_cidr_block         = local.secondary_cidr
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.secondary.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway.secondary.association_default_route_table_id
}

resource "aws_ec2_transit_gateway_route" "secondary_to_primary" {
  provider                       = aws.west
  destination_cidr_block         = local.primary_cidr
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment.regions.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway.secondary.association_default_route_table_id

  depends_on = [aws_ec2_transit_gateway_peering_attachment_accepter.regions]
}

resource "aws_route" "primary_private_to_secondary" {
  for_each = module.network_primary.private_route_table_ids

  route_table_id         = each.value
  destination_cidr_block = local.secondary_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.primary.id
}

resource "aws_route" "secondary_private_to_primary" {
  provider = aws.west
  for_each = module.network_secondary.private_route_table_ids

  route_table_id         = each.value
  destination_cidr_block = local.primary_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.secondary.id
}

module "security_primary" {
  source = "./modules/security"

  name_prefix          = var.name_prefix
  name                 = "use1"
  vpc_id               = module.network_primary.vpc_id
  vpc_cidr             = local.primary_cidr
  peer_cidr            = local.secondary_cidr
  edge_ingress_cidrs   = var.edge_ingress_cidrs
  operator_cidrs       = var.operator_cidrs
  boundary_controllers = true
}

module "security_secondary" {
  source      = "./modules/security"
  name_prefix = var.name_prefix
  providers = {
    aws = aws.west
  }

  name                 = "usw2"
  vpc_id               = module.network_secondary.vpc_id
  vpc_cidr             = local.secondary_cidr
  peer_cidr            = local.primary_cidr
  edge_ingress_cidrs   = var.edge_ingress_cidrs
  operator_cidrs       = var.operator_cidrs
  boundary_controllers = false
}
