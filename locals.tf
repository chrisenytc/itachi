# =============================================================================
# Addresses and names
# =============================================================================
# Changing a CIDR replaces the VPC. The two /16s must not overlap, because
# the Transit Gateway routes one into the other. 10.0.0.0/16 and 10.1.0.0/16
# leave the rest of 10/8 free for a later environment.
#
# Public subnets are /24s and only hold load balancers and NAT gateways.
# Private subnets are /20s (4094 addresses each) for clients and pods.
# Raft voters are one per private subnet, which is why there are three of
# each and not two.
#
# If an account has an Availability Zone disabled, override the variables.
# Do not switch this to a data source that sorts zones at plan time: a
# change in AWS's ordering would replace the subnets.

locals {
  account_id = data.aws_caller_identity.current.account_id

  primary_cidr   = "10.0.0.0/16"
  secondary_cidr = "10.1.0.0/16"

  primary_public_subnets    = ["10.0.0.0/24", "10.0.1.0/24", "10.0.2.0/24"]
  primary_private_subnets   = ["10.0.16.0/20", "10.0.32.0/20", "10.0.48.0/20"]
  secondary_public_subnets  = ["10.1.0.0/24", "10.1.1.0/24", "10.1.2.0/24"]
  secondary_private_subnets = ["10.1.16.0/20", "10.1.32.0/20", "10.1.48.0/20"]

  # Seven years. HIPAA documentation retention is six years (45 CFR 164.530(j)).
  # PCI DSS requires at least one year of audit logs, with three months
  # immediately available. CloudWatch retention must be one of AWS's allowed
  # values; 2557 days is the seven-year step.
  audit_retention_days = 2555

  # Same string as the trail bucket policy. Derived once so a rename
  # cannot update the trail and leave the policy matching the old name.
  cloudtrail_name = "${var.name_prefix}-management"
  nomad_issuer    = var.nomad_issuer

  # Operators set boundary_api_hostname to the public name they put in DNS
  # in front of the Boundary load balancer. The default only resolves inside
  # the VPCs. The name is a certificate SAN, so changing it rolls servers.
  boundary_api_hostname = var.boundary_api_hostname != "" ? var.boundary_api_hostname : "boundary.${var.private_zone_name}"

  # The instance role is scoped to these ARNs. The agent on the node writes
  # to the same paths, using NAME_PREFIX from user data. A prefix other than
  # the one baked into an older AMI orphans the streams.
  log_groups = {
    use1 = {
      vault      = "/${var.name_prefix}/use1/vault"
      consul     = "/${var.name_prefix}/use1/consul"
      nomad      = "/${var.name_prefix}/use1/nomad"
      boundary   = "/${var.name_prefix}/use1/boundary"
      sessions   = "/${var.name_prefix}/use1/sessions"
      cloudtrail = "/${var.name_prefix}/use1/cloudtrail"
    }
    usw2 = {
      vault    = "/${var.name_prefix}/usw2/vault"
      consul   = "/${var.name_prefix}/usw2/consul"
      nomad    = "/${var.name_prefix}/usw2/nomad"
      boundary = "/${var.name_prefix}/usw2/boundary"
      sessions = "/${var.name_prefix}/usw2/sessions"
    }
  }
}
