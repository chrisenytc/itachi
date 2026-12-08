# =============================================================================
# Edges
# =============================================================================
# Two calls, two providers. See modules/edge. The internal cluster load
# balancer is created only by the primary call. DNS for
# boundary-cluster.<private_zone_name> is in dns.tf and points at that load balancer.

module "edge_primary" {
  source = "./modules/edge"

  name_prefix                        = var.name_prefix
  name                               = "use1"
  vpc_id                             = module.network_primary.vpc_id
  public_subnet_ids                  = module.network_primary.public_subnet_ids
  private_subnet_ids                 = module.network_primary.private_subnet_ids
  alb_security_group_id              = module.security_primary.alb_security_group_id
  boundary_nlb_security_group_id     = module.security_primary.boundary_nlb_security_group_id
  boundary_cluster_security_group_id = module.security_primary.boundary_cluster_nlb_security_group_id
  log_bucket_id                      = module.elb_use1.id
  certificate_arn                    = var.acm_certificate_arn
  audit_kms_key_arn                  = module.kms_audit_use1.arn
  controllers                        = true
}

module "edge_secondary" {
  source      = "./modules/edge"
  name_prefix = var.name_prefix
  providers = {
    aws = aws.west
  }

  name                           = "usw2"
  vpc_id                         = module.network_secondary.vpc_id
  public_subnet_ids              = module.network_secondary.public_subnet_ids
  private_subnet_ids             = module.network_secondary.private_subnet_ids
  alb_security_group_id          = module.security_secondary.alb_security_group_id
  boundary_nlb_security_group_id = module.security_secondary.boundary_nlb_security_group_id
  log_bucket_id                  = module.elb_usw2.id
  certificate_arn                = var.acm_certificate_arn_west
  audit_kms_key_arn              = module.kms_audit_usw2.arn
  controllers                    = false
}
