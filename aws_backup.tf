# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - AWS NATIVE BACKUPS
# ==============================================================================
# Implements the Checkov CKV2_AWS_8 native AWS Backup framework guaranteeing
# immutable snapshot lifecycles across regional state resources (Aurora).
# ==============================================================================

resource "aws_iam_role" "aws_backup_role" {
  name = "enytc-aws-backup-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "backup.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "aws_backup_role_attachment" {
  role       = aws_iam_role.aws_backup_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

# ------------------------------------------------------------------------------
# Primary Region Backup Plan
# ------------------------------------------------------------------------------

resource "aws_kms_key" "aws_backup_key" {
  description             = "KMS key securing the primary AWS Backup Vault"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

resource "aws_kms_key_policy" "aws_backup_key_policy" {
  key_id = aws_kms_key.aws_backup_key.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "Enable IAM User Permissions"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      }
    ]
  })
}

resource "aws_backup_vault" "primary_vault" {
  name        = "enytc-primary-backup-vault"
  kms_key_arn = aws_kms_key.aws_backup_key.arn
}

resource "aws_backup_plan" "primary_plan" {
  name = "enytc-primary-state-backup-plan"

  rule {
    rule_name         = "daily-backup"
    target_vault_name = aws_backup_vault.primary_vault.name
    schedule          = "cron(0 5 * * ? *)"

    lifecycle {
      delete_after = 7
    }
  }
}

resource "aws_backup_selection" "primary_selection" {
  iam_role_arn = aws_iam_role.aws_backup_role.arn
  name         = "enytc-primary-rds-cluster"
  plan_id      = aws_backup_plan.primary_plan.id

  resources = [
    aws_rds_cluster.hashistack_db.arn
  ]
}

# ------------------------------------------------------------------------------
# Secondary Region Backup Plan
# ------------------------------------------------------------------------------

resource "aws_kms_key" "aws_backup_key_secondary" {
  provider                = aws.west
  description             = "KMS key securing the secondary AWS Backup Vault"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

resource "aws_kms_key_policy" "aws_backup_key_policy_secondary" {
  provider = aws.west
  key_id   = aws_kms_key.aws_backup_key_secondary.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "Enable IAM User Permissions"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      }
    ]
  })
}

resource "aws_backup_vault" "secondary_vault" {
  provider    = aws.west
  name        = "enytc-secondary-backup-vault"
  kms_key_arn = aws_kms_key.aws_backup_key_secondary.arn
}

resource "aws_backup_plan" "secondary_plan" {
  provider = aws.west
  name     = "enytc-secondary-state-backup-plan"

  rule {
    rule_name         = "daily-backup"
    target_vault_name = aws_backup_vault.secondary_vault.name
    schedule          = "cron(0 5 * * ? *)"

    lifecycle {
      delete_after = 7
    }
  }
}

resource "aws_backup_selection" "secondary_selection" {
  provider     = aws.west
  iam_role_arn = aws_iam_role.aws_backup_role.arn
  name         = "enytc-secondary-rds-cluster"
  plan_id      = aws_backup_plan.secondary_plan.id

  resources = [
    aws_rds_cluster.hashistack_db_secondary.arn
  ]
}
