# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - DOMAIN NETWORKING
# ==============================================================================
# This file provisions the AWS Route 53 Hosted Zone specifically mapping the
# primary human-readable domain to our internal Network Load Balancer (NLB).
# ==============================================================================

# ------------------------------------------------------------------------------
# Route 53 Hosted Zone
# ------------------------------------------------------------------------------
# The authoritative DNS zone for the organization's root domain.
resource "aws_route53_zone" "primary" {
  name = "enytc.network"

  # As this relates to an internal NLB, we ensure the Domain is kept internal
  # strictly mapped to our Production VPC. This creates a Private Hosted Zone.
  vpc {
    vpc_id = module.network_primary.vpc_id
  }

  tags = {
    Name        = "enytc-primary-hosted-zone"
    Environment = "Production"
  }
}

# ------------------------------------------------------------------------------
# Route 53 Multi-Region Active-Active Topology (Latency-Based)
# ------------------------------------------------------------------------------
# Maps the wildcard domain (*.enytc.network) uniformly to both clusters based on
# the physical location of the user submitting the DNS query. Both Load Balancers
# ingest and process traffic dynamically. If one side mathematically drops perfectly,
# `evaluate_target_health` triggers Route 53 to divert 100% of global queries to 
# the surviving edge router entirely seamlessly.
# ------------------------------------------------------------------------------

resource "aws_route53_record" "wildcard_nlb_primary" {
  zone_id = aws_route53_zone.primary.zone_id
  name    = "*.enytc.network"
  type    = "A"

  latency_routing_policy {
    region = "us-east-1"
  }

  set_identifier = "enytc-primary-us-east-1"

  alias {
    name                   = aws_lb.primary_ingress.dns_name
    zone_id                = aws_lb.primary_ingress.zone_id
    evaluate_target_health = true # Shunts traffic away dynamically if the region dies
  }
}

resource "aws_route53_record" "wildcard_nlb_secondary" {
  zone_id = aws_route53_zone.primary.zone_id
  name    = "*.enytc.network"
  type    = "A"

  latency_routing_policy {
    region = "us-west-2"
  }

  set_identifier = "enytc-secondary-us-west-2"

  alias {
    name                   = aws_lb.secondary_ingress.dns_name
    zone_id                = aws_lb.secondary_ingress.zone_id
    evaluate_target_health = true
  }
}
