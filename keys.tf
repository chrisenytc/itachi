# =============================================================================
# Customer-managed keys
# =============================================================================
# One key per job, per Region, except the Boundary keys. Boundary's worker-auth
# key must be the same key material on controllers and on workers in both
# Regions, so that key is multi-Region and replicated. Root and recovery are
# multi-Region too, so a failover runbook can start controllers in us-west-2
# without minting a new key. A new root key cannot read the existing database.
#
# Vault seal keys are NOT replicas of each other. Each Region runs its own
# Vault raft cluster. Sharing a seal key would couple their failure domains
# for no OSS replication benefit: Vault OSS does not replicate.
#
# The AWS-managed aws/ebs and aws/rds keys are not used. They cannot be
# constrained with IAM, and a snapshot copied to another account can come
# along more easily than a grant on a customer key.

module "kms_audit_use1" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  name        = "audit-use1"
  description = "CloudTrail, Config, flow logs, and CloudWatch audit logs in us-east-1."

  allow_cloudwatch_logs = true
  allow_cloudtrail      = true
  allow_s3              = true
}

module "kms_audit_usw2" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  providers = {
    aws = aws.west
  }

  name        = "audit-usw2"
  description = "Config, flow logs, and CloudWatch audit logs in us-west-2."

  allow_cloudwatch_logs = true
  allow_s3              = true
}

module "kms_data_use1" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  name        = "data-use1"
  description = "Raft backup objects and Secrets Manager in us-east-1."

  allow_s3             = true
  allow_secretsmanager = true
  allow_backup         = true
}

module "kms_data_usw2" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  providers = {
    aws = aws.west
  }

  name        = "data-usw2"
  description = "Raft backup replicas and Secrets Manager replicas in us-west-2."

  allow_s3             = true
  allow_secretsmanager = true
  allow_backup         = true
}

module "kms_ebs_use1" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  name        = "ebs-use1"
  description = "Instance volumes in us-east-1."

  allow_autoscaling = true
  allow_backup      = true
}

module "kms_ebs_usw2" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  providers = {
    aws = aws.west
  }

  name        = "ebs-usw2"
  description = "Instance volumes in us-west-2, including copied AMIs."

  allow_autoscaling = true
  allow_backup      = true
}

module "kms_rds_use1" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  name        = "rds-use1"
  description = "Aurora storage and Performance Insights in us-east-1."

  allow_rds    = true
  allow_backup = true
}

module "kms_rds_usw2" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  providers = {
    aws = aws.west
  }

  name        = "rds-usw2"
  description = "Aurora storage and Performance Insights in us-west-2."

  allow_rds    = true
  allow_backup = true
}

module "kms_vault_use1" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  name        = "vault-seal-use1"
  description = "Auto-unseal key for the us-east-1 Vault raft cluster."
}

module "kms_vault_usw2" {
  source      = "./modules/kms"
  name_prefix = var.name_prefix
  providers = {
    aws = aws.west
  }

  name        = "vault-seal-usw2"
  description = "Auto-unseal key for the us-west-2 Vault raft cluster. Not a replica of the east key."
}

module "kms_boundary_root" {
  source       = "./modules/kms"
  name_prefix  = var.name_prefix
  name         = "boundary-root"
  description  = "Boundary root key. Loss of this key is loss of the Boundary database."
  multi_region = true
}

module "kms_boundary_worker" {
  source       = "./modules/kms"
  name_prefix  = var.name_prefix
  name         = "boundary-worker-auth"
  description  = "Boundary worker-auth key. Controllers and workers in both Regions must use this key material."
  multi_region = true
}

module "kms_boundary_recovery" {
  source       = "./modules/kms"
  name_prefix  = var.name_prefix
  name         = "boundary-recovery"
  description  = "Boundary recovery key. Controllers only. Not granted to client nodes."
  multi_region = true
}

resource "aws_kms_replica_key" "boundary_root" {
  provider        = aws.west
  description     = "Replica of the Boundary root key for a west failover."
  primary_key_arn = module.kms_boundary_root.arn
  policy          = module.kms_boundary_root.policy
}

resource "aws_kms_replica_key" "boundary_worker" {
  provider        = aws.west
  description     = "Replica of the Boundary worker-auth key."
  primary_key_arn = module.kms_boundary_worker.arn
  policy          = module.kms_boundary_worker.policy
}

resource "aws_kms_replica_key" "boundary_recovery" {
  provider        = aws.west
  description     = "Replica of the Boundary recovery key."
  primary_key_arn = module.kms_boundary_recovery.arn
  policy          = module.kms_boundary_recovery.policy
}

resource "aws_kms_alias" "boundary_root_west" {
  provider      = aws.west
  name          = "alias/${var.name_prefix}-boundary-root-usw2"
  target_key_id = aws_kms_replica_key.boundary_root.key_id
}

resource "aws_kms_alias" "boundary_worker_west" {
  provider      = aws.west
  name          = "alias/${var.name_prefix}-boundary-worker-auth-usw2"
  target_key_id = aws_kms_replica_key.boundary_worker.key_id
}

resource "aws_kms_alias" "boundary_recovery_west" {
  provider      = aws.west
  name          = "alias/${var.name_prefix}-boundary-recovery-usw2"
  target_key_id = aws_kms_replica_key.boundary_recovery.key_id
}
