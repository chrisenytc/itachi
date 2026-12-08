# =============================================================================
# Buckets, access logs, and replication
# =============================================================================
# Two access-log buckets per Region point at each other. A bucket cannot
# usefully log to itself, and a module cannot take the other module's name
# without a dependency cycle, so the logging resources live here.
#
# Replication does not copy delete markers. Emptying a bucket in one Region
# must not empty the copy. The IAM role matches arn:aws:s3:::${var.name_prefix}-* rather
# than each bucket ARN: the names are assigned at apply, and referencing
# them from both the role and the replication configuration is a cycle.
# Do not create unrelated buckets with that prefix in this account; the
# replication role would be able to read them.
#
# ELB buckets use SSE-S3. A CMK on that bucket makes the load balancer
# silently stop writing logs. Every other bucket uses a Regional CMK, and
# the replica uses the other Region's key. The previous configuration
# encrypted a us-west-2 bucket with a us-east-1 key, which cannot work.

resource "aws_iam_role" "replication" {
  name = "${var.name_prefix}-s3-replication"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "s3.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "replication" {
  name = "replicate"
  role = aws_iam_role.replication.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetReplicationConfiguration",
          "s3:ListBucket",
        ]
        Resource = "arn:aws:s3:::${var.name_prefix}-*"
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObjectVersionForReplication",
          "s3:GetObjectVersionAcl",
          "s3:GetObjectVersionTagging",
        ]
        Resource = "arn:aws:s3:::${var.name_prefix}-*/*"
      },
      {
        Effect = "Allow"
        Action = [
          "s3:ReplicateObject",
          "s3:ReplicateTags",
        ]
        Resource = "arn:aws:s3:::${var.name_prefix}-*/*"
      },
      {
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:DescribeKey",
        ]
        Resource = [
          module.kms_audit_use1.arn,
          module.kms_audit_usw2.arn,
          module.kms_data_use1.arn,
          module.kms_data_usw2.arn,
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "kms:Encrypt",
          "kms:GenerateDataKey",
        ]
        Resource = [
          module.kms_audit_use1.arn,
          module.kms_audit_usw2.arn,
          module.kms_data_use1.arn,
          module.kms_data_usw2.arn,
        ]
      },
    ]
  })
}

module "access_use1" {
  source                     = "./modules/s3_bucket"
  name_prefix                = "${var.name_prefix}-access-use1-"
  expiration_days            = local.audit_retention_days
  receive_server_access_logs = true
}

module "access_terminal_use1" {
  source                     = "./modules/s3_bucket"
  name_prefix                = "${var.name_prefix}-access-term-use1-"
  expiration_days            = local.audit_retention_days
  receive_server_access_logs = true
}

module "access_usw2" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix                = "${var.name_prefix}-access-usw2-"
  expiration_days            = local.audit_retention_days
  receive_server_access_logs = true
}

module "access_terminal_usw2" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix                = "${var.name_prefix}-access-term-usw2-"
  expiration_days            = local.audit_retention_days
  receive_server_access_logs = true
}

resource "aws_s3_bucket_logging" "access_use1" {
  bucket        = module.access_use1.id
  target_bucket = module.access_terminal_use1.id
  target_prefix = "access/"
}

resource "aws_s3_bucket_logging" "access_terminal_use1" {
  bucket        = module.access_terminal_use1.id
  target_bucket = module.access_use1.id
  target_prefix = "terminal/"
}

resource "aws_s3_bucket_logging" "access_usw2" {
  provider      = aws.west
  bucket        = module.access_usw2.id
  target_bucket = module.access_terminal_usw2.id
  target_prefix = "access/"
}

resource "aws_s3_bucket_logging" "access_terminal_usw2" {
  provider      = aws.west
  bucket        = module.access_terminal_usw2.id
  target_bucket = module.access_usw2.id
  target_prefix = "terminal/"
}

module "cloudtrail" {
  source                = "./modules/s3_bucket"
  name_prefix           = "${var.name_prefix}-cloudtrail-"
  kms_key_arn           = module.kms_audit_use1.arn
  access_log_bucket_id  = module.access_use1.id
  expiration_days       = local.audit_retention_days
  object_lock           = true
  cloudtrail_trail_name = local.cloudtrail_name

  replication = {
    role_arn               = aws_iam_role.replication.arn
    destination_bucket_arn = module.cloudtrail_replica.arn
    destination_kms_arn    = module.kms_audit_usw2.arn
  }
}

module "cloudtrail_replica" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix                  = "${var.name_prefix}-cloudtrail-rep-"
  kms_key_arn                  = module.kms_audit_usw2.arn
  access_log_bucket_id         = module.access_usw2.id
  expiration_days              = local.audit_retention_days
  object_lock                  = true
  replication_source_role_arns = [aws_iam_role.replication.arn]
}

module "config_use1" {
  source               = "./modules/s3_bucket"
  name_prefix          = "${var.name_prefix}-config-use1-"
  kms_key_arn          = module.kms_audit_use1.arn
  access_log_bucket_id = module.access_use1.id
  expiration_days      = local.audit_retention_days
  object_lock          = true
  config_delivery      = true

  replication = {
    role_arn               = aws_iam_role.replication.arn
    destination_bucket_arn = module.config_use1_replica.arn
    destination_kms_arn    = module.kms_audit_usw2.arn
  }
}

module "config_use1_replica" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix                  = "${var.name_prefix}-config-use1-rep-"
  kms_key_arn                  = module.kms_audit_usw2.arn
  access_log_bucket_id         = module.access_usw2.id
  expiration_days              = local.audit_retention_days
  object_lock                  = true
  replication_source_role_arns = [aws_iam_role.replication.arn]
}

module "config_usw2" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix          = "${var.name_prefix}-config-usw2-"
  kms_key_arn          = module.kms_audit_usw2.arn
  access_log_bucket_id = module.access_usw2.id
  expiration_days      = local.audit_retention_days
  object_lock          = true
  config_delivery      = true

  replication = {
    role_arn               = aws_iam_role.replication.arn
    destination_bucket_arn = module.config_usw2_replica.arn
    destination_kms_arn    = module.kms_audit_use1.arn
  }
}

module "config_usw2_replica" {
  source                       = "./modules/s3_bucket"
  name_prefix                  = "${var.name_prefix}-config-usw2-rep-"
  kms_key_arn                  = module.kms_audit_use1.arn
  access_log_bucket_id         = module.access_use1.id
  expiration_days              = local.audit_retention_days
  object_lock                  = true
  replication_source_role_arns = [aws_iam_role.replication.arn]
}

module "flow_use1" {
  source               = "./modules/s3_bucket"
  name_prefix          = "${var.name_prefix}-flow-use1-"
  kms_key_arn          = module.kms_audit_use1.arn
  access_log_bucket_id = module.access_use1.id
  expiration_days      = local.audit_retention_days
  object_lock          = true
  flow_log_delivery    = true

  replication = {
    role_arn               = aws_iam_role.replication.arn
    destination_bucket_arn = module.flow_use1_replica.arn
    destination_kms_arn    = module.kms_audit_usw2.arn
  }
}

module "flow_use1_replica" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix                  = "${var.name_prefix}-flow-use1-rep-"
  kms_key_arn                  = module.kms_audit_usw2.arn
  access_log_bucket_id         = module.access_usw2.id
  expiration_days              = local.audit_retention_days
  object_lock                  = true
  replication_source_role_arns = [aws_iam_role.replication.arn]
}

module "flow_usw2" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix          = "${var.name_prefix}-flow-usw2-"
  kms_key_arn          = module.kms_audit_usw2.arn
  access_log_bucket_id = module.access_usw2.id
  expiration_days      = local.audit_retention_days
  object_lock          = true
  flow_log_delivery    = true

  replication = {
    role_arn               = aws_iam_role.replication.arn
    destination_bucket_arn = module.flow_usw2_replica.arn
    destination_kms_arn    = module.kms_audit_use1.arn
  }
}

module "flow_usw2_replica" {
  source                       = "./modules/s3_bucket"
  name_prefix                  = "${var.name_prefix}-flow-usw2-rep-"
  kms_key_arn                  = module.kms_audit_use1.arn
  access_log_bucket_id         = module.access_use1.id
  expiration_days              = local.audit_retention_days
  object_lock                  = true
  replication_source_role_arns = [aws_iam_role.replication.arn]
}

module "elb_use1" {
  source               = "./modules/s3_bucket"
  name_prefix          = "${var.name_prefix}-elb-use1-"
  access_log_bucket_id = module.access_use1.id
  expiration_days      = local.audit_retention_days
  object_lock          = true
  elb_access_logs      = true

  replication = {
    role_arn               = aws_iam_role.replication.arn
    destination_bucket_arn = module.elb_use1_replica.arn
  }
}

module "elb_use1_replica" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix                  = "${var.name_prefix}-elb-use1-rep-"
  access_log_bucket_id         = module.access_usw2.id
  expiration_days              = local.audit_retention_days
  object_lock                  = true
  replication_source_role_arns = [aws_iam_role.replication.arn]
}

module "elb_usw2" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix          = "${var.name_prefix}-elb-usw2-"
  access_log_bucket_id = module.access_usw2.id
  expiration_days      = local.audit_retention_days
  object_lock          = true
  elb_access_logs      = true

  replication = {
    role_arn               = aws_iam_role.replication.arn
    destination_bucket_arn = module.elb_usw2_replica.arn
  }
}

module "elb_usw2_replica" {
  source                       = "./modules/s3_bucket"
  name_prefix                  = "${var.name_prefix}-elb-usw2-rep-"
  access_log_bucket_id         = module.access_use1.id
  expiration_days              = local.audit_retention_days
  object_lock                  = true
  replication_source_role_arns = [aws_iam_role.replication.arn]
}

module "raft" {
  source               = "./modules/s3_bucket"
  name_prefix          = "${var.name_prefix}-raft-"
  kms_key_arn          = module.kms_data_use1.arn
  access_log_bucket_id = module.access_use1.id
  expiration_days      = local.audit_retention_days
  object_lock          = true

  replication = {
    role_arn               = aws_iam_role.replication.arn
    destination_bucket_arn = module.raft_replica.arn
    destination_kms_arn    = module.kms_data_usw2.arn
  }
}

module "raft_replica" {
  source = "./modules/s3_bucket"
  providers = {
    aws = aws.west
  }

  name_prefix                  = "${var.name_prefix}-raft-rep-"
  kms_key_arn                  = module.kms_data_usw2.arn
  access_log_bucket_id         = module.access_usw2.id
  expiration_days              = local.audit_retention_days
  object_lock                  = true
  replication_source_role_arns = [aws_iam_role.replication.arn]
}
