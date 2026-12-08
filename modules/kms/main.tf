# =============================================================================
# Customer-managed KMS key
# =============================================================================
# Why a module: every key needs the same root statement, rotation, deletion
# window, and a slightly different set of service principals. Copying that
# JSON into each stack is how the previous keys ended up with a 7-day
# deletion window and no service grant, which breaks RDS, Auto Scaling, and
# CloudWatch as soon as you leave the AWS-managed key.
#
# Resource "*" inside a key policy is correct. KMS key policies do not
# support a key ARN in Resource; the key the policy is attached to is the
# scope. Tightening is done with principals and conditions, not Resource.

terraform {
  required_version = ">= 1.17.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region

  root_statement = {
    Sid       = "EnableIAMPolicies"
    Effect    = "Allow"
    Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
    Action    = "kms:*"
    Resource  = "*"
  }

  cloudwatch_statement = var.allow_cloudwatch_logs ? [{
    Sid       = "AllowCloudWatchLogs"
    Effect    = "Allow"
    Principal = { Service = "logs.${local.region}.amazonaws.com" }
    Action = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:Describe*",
    ]
    Resource = "*"
    Condition = {
      ArnLike = {
        "kms:EncryptionContext:aws:logs:arn" = "arn:aws:logs:${local.region}:${local.account_id}:*"
      }
    }
  }] : []

  cloudtrail_statement = var.allow_cloudtrail ? [{
    Sid       = "AllowCloudTrail"
    Effect    = "Allow"
    Principal = { Service = "cloudtrail.amazonaws.com" }
    Action = [
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
    ]
    Resource = "*"
    Condition = {
      StringEquals = {
        "aws:SourceAccount" = local.account_id
      }
    }
  }] : []

  s3_statement = var.allow_s3 ? [{
    Sid       = "AllowS3"
    Effect    = "Allow"
    Principal = { Service = "s3.amazonaws.com" }
    Action = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:Describe*",
    ]
    Resource = "*"
    Condition = {
      StringEquals = {
        "kms:ViaService"    = "s3.${local.region}.amazonaws.com"
        "aws:SourceAccount" = local.account_id
      }
    }
  }] : []

  secrets_statement = var.allow_secretsmanager ? [{
    Sid       = "AllowSecretsManager"
    Effect    = "Allow"
    Principal = { Service = "secretsmanager.amazonaws.com" }
    Action = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:Describe*",
    ]
    Resource = "*"
    Condition = {
      StringEquals = {
        "kms:ViaService"    = "secretsmanager.${local.region}.amazonaws.com"
        "aws:SourceAccount" = local.account_id
      }
    }
  }] : []

  rds_statement = var.allow_rds ? [{
    Sid       = "AllowRDS"
    Effect    = "Allow"
    Principal = { Service = "rds.amazonaws.com" }
    Action = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:CreateGrant",
      "kms:Describe*",
      "kms:ListGrants",
      "kms:RevokeGrant",
    ]
    Resource = "*"
    Condition = {
      StringEquals = {
        "kms:ViaService" = "rds.${local.region}.amazonaws.com"
      }
    }
  }] : []

  backup_statement = var.allow_backup ? [{
    Sid       = "AllowAWSBackup"
    Effect    = "Allow"
    Principal = { Service = "backup.amazonaws.com" }
    Action = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:CreateGrant",
      "kms:Describe*",
    ]
    Resource = "*"
    Condition = {
      StringEquals = {
        "aws:SourceAccount" = local.account_id
      }
    }
  }] : []

  # CreateGrant is split from Encrypt/Decrypt. GrantIsForAWSResource is only
  # present on CreateGrant calls. Putting it on Encrypt makes volume creation fail.
  # Two separate conditionals. A single ternary whose true branch is a
  # two-element tuple and whose false branch is empty is a type error:
  # Terraform will not unify tuples of different lengths.
  autoscaling_use = var.allow_autoscaling ? [{
    Sid    = "AllowAutoScalingUseOfKey"
    Effect = "Allow"
    Principal = {
      AWS = "arn:aws:iam::${local.account_id}:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling"
    }
    Action = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:Describe*",
    ]
    Resource = "*"
  }] : []

  autoscaling_grant = var.allow_autoscaling ? [{
    Sid    = "AllowAutoScalingCreateGrant"
    Effect = "Allow"
    Principal = {
      AWS = "arn:aws:iam::${local.account_id}:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling"
    }
    Action   = ["kms:CreateGrant"]
    Resource = "*"
    Condition = {
      Bool = {
        "kms:GrantIsForAWSResource" = "true"
      }
    }
  }] : []

  statements = concat(
    [local.root_statement],
    local.cloudwatch_statement,
    local.cloudtrail_statement,
    local.s3_statement,
    local.secrets_statement,
    local.rds_statement,
    local.backup_statement,
    local.autoscaling_use,
    local.autoscaling_grant,
  )
}

resource "aws_kms_key" "this" {
  description             = var.description
  deletion_window_in_days = 30
  enable_key_rotation     = true
  multi_region            = var.multi_region
  key_usage               = "ENCRYPT_DECRYPT"

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.statements
  })

  tags = {
    Name = var.name
  }
}

resource "aws_kms_alias" "this" {
  name          = "alias/${var.name_prefix}-${var.name}"
  target_key_id = aws_kms_key.this.key_id
}
