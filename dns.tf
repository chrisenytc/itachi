# =============================================================================
# Private DNS
# =============================================================================
# var.private_zone_name is private and associated with both VPCs. It is not the
# public application zone, and these records are not a failover product.
# Aurora, Vault, and Boundary are active-passive; publishing latency-based
# records to both Regions would send writes at a reader.
#
# boundary-cluster is the address workers dial. It is the internal load
# balancer in us-east-1, reached from us-west-2 over the Transit Gateway.
# Do not point it at the public load balancer: that path is for operators
# and is restricted to operator_cidrs.

resource "aws_route53_zone" "internal" {
  name    = var.private_zone_name
  comment = "Private zone for cluster addresses. Not the public application zone."

  vpc {
    vpc_id = module.network_primary.vpc_id
  }
}

resource "aws_route53_vpc_association_authorization" "secondary" {
  vpc_id     = module.network_secondary.vpc_id
  vpc_region = "us-west-2"
  zone_id    = aws_route53_zone.internal.zone_id
}

resource "aws_route53_zone_association" "secondary" {
  provider = aws.west
  vpc_id   = aws_route53_vpc_association_authorization.secondary.vpc_id
  zone_id  = aws_route53_vpc_association_authorization.secondary.zone_id
}

resource "aws_route53_record" "boundary_cluster" {
  zone_id = aws_route53_zone.internal.zone_id
  name    = "boundary-cluster.${var.private_zone_name}"
  type    = "A"

  alias {
    name                   = module.edge_primary.boundary_cluster_dns_name
    zone_id                = module.edge_primary.boundary_cluster_zone_id
    evaluate_target_health = true
  }
}

resource "aws_route53_record" "boundary_api" {
  count = var.boundary_api_hostname == "" ? 1 : 0

  zone_id = aws_route53_zone.internal.zone_id
  name    = "boundary.${var.private_zone_name}"
  type    = "A"

  alias {
    name                   = module.edge_primary.boundary_dns_name
    zone_id                = module.edge_primary.boundary_zone_id
    evaluate_target_health = true
  }
}
