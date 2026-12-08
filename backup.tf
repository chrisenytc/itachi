# =============================================================================
# AWS Backup
# =============================================================================
# Vault lock is governance mode: changeable_for_days is omitted on purpose.
# Setting it starts a clock, and when the clock ends the lock becomes
# compliance mode and cannot be removed, including by the root user. Governance
# mode can be removed by an administrator, and CloudTrail records that.
# Minimum retention is 35 days, which matches Aurora. Maximum is 2555 days.
#
# Daily recovery points are deleted after 35 days. Weekly points move to cold
# storage and are kept for seven years. Both are copied to the other Region.
# The selection is the Backup=true tag, which the compute module sets on
# volumes and database.tf sets on Aurora. A resource without the tag is not
# in this plan; that is visible in the plan rather than implicit.
#
# Raft snapshots are not in AWS Backup. They are files written by the node
# to the raft bucket, which has its own object lock and replication.

resource "aws_backup_vault" "primary" {
  name        = "${var.name_prefix}-use1"
  kms_key_arn = module.kms_data_use1.arn
}

resource "aws_backup_vault" "secondary" {
  provider    = aws.west
  name        = "${var.name_prefix}-usw2"
  kms_key_arn = module.kms_data_usw2.arn
}

resource "aws_backup_vault_lock_configuration" "primary" {
  backup_vault_name  = aws_backup_vault.primary.name
  min_retention_days = 35
  max_retention_days = 2555
}

resource "aws_backup_vault_lock_configuration" "secondary" {
  provider           = aws.west
  backup_vault_name  = aws_backup_vault.secondary.name
  min_retention_days = 35
  max_retention_days = 2555
}

resource "aws_iam_role" "backup" {
  name = "${var.name_prefix}-backup"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "backup.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "backup" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

resource "aws_iam_role_policy_attachment" "backup_restore" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores"
}

resource "aws_backup_plan" "primary" {
  name = "${var.name_prefix}-use1"

  rule {
    rule_name         = "daily"
    target_vault_name = aws_backup_vault.primary.name
    schedule          = "cron(0 5 * * ? *)"
    start_window      = 60
    completion_window = 180

    lifecycle {
      delete_after = 35
    }

    copy_action {
      destination_vault_arn = aws_backup_vault.secondary.arn
      lifecycle {
        delete_after = 35
      }
    }
  }

  rule {
    rule_name         = "weekly"
    target_vault_name = aws_backup_vault.primary.name
    schedule          = "cron(0 6 ? * SUN *)"
    start_window      = 60
    completion_window = 360

    lifecycle {
      cold_storage_after = 30
      delete_after       = 2555
    }

    copy_action {
      destination_vault_arn = aws_backup_vault.secondary.arn
      lifecycle {
        cold_storage_after = 30
        delete_after       = 2555
      }
    }
  }
}

resource "aws_backup_plan" "secondary" {
  provider = aws.west
  name     = "${var.name_prefix}-usw2"

  rule {
    rule_name         = "daily"
    target_vault_name = aws_backup_vault.secondary.name
    schedule          = "cron(0 5 * * ? *)"
    start_window      = 60
    completion_window = 180

    lifecycle {
      delete_after = 35
    }

    copy_action {
      destination_vault_arn = aws_backup_vault.primary.arn
      lifecycle {
        delete_after = 35
      }
    }
  }

  rule {
    rule_name         = "weekly"
    target_vault_name = aws_backup_vault.secondary.name
    schedule          = "cron(0 6 ? * SUN *)"
    start_window      = 60
    completion_window = 360

    lifecycle {
      cold_storage_after = 30
      delete_after       = 2555
    }

    copy_action {
      destination_vault_arn = aws_backup_vault.primary.arn
      lifecycle {
        cold_storage_after = 30
        delete_after       = 2555
      }
    }
  }
}

resource "aws_backup_selection" "primary" {
  name         = "tagged"
  iam_role_arn = aws_iam_role.backup.arn
  plan_id      = aws_backup_plan.primary.id

  selection_tag {
    type  = "STRINGEQUALS"
    key   = "Backup"
    value = "true"
  }
}

resource "aws_backup_selection" "secondary" {
  provider     = aws.west
  name         = "tagged"
  iam_role_arn = aws_iam_role.backup.arn
  plan_id      = aws_backup_plan.secondary.id

  selection_tag {
    type  = "STRINGEQUALS"
    key   = "Backup"
    value = "true"
  }
}
