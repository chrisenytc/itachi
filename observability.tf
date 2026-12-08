# =============================================================================
# Detection and audit
# =============================================================================
# One multi-Region CloudTrail. Two trails, one per Region, double-log global
# events and complicate the bucket policy. Log file validation is on so a
# deleted or edited object can be detected. The trail name is local.cloudtrail_name
# and the bucket policy was built from that same string, so the policy exists
# before the trail resource does. Do not rename one of them.
#
# GuardDuty, Security Hub, and Config run in both Regions. Global resource
# types are recorded only by the primary Config recorder; recording them in
# both Regions creates conflicting configuration items.
#
# Security Hub standard ARNs are the published ones as of this writing. If
# apply returns SubscriptionNotFound, the version in that partition moved
# and the ARN in this file is what you change. Do not point it at a guessed
# conformance-pack object in someone else's bucket.
#
# Session Manager preferences are the document SSM-SessionManagerRunShell,
# which is the name the console reads. If the account already has that
# document, import it before apply. Sessions land in the Regional log group,
# which is KMS-encrypted. The operator's own role also needs kms:Decrypt on
# the audit key or the session will open and then fail.

resource "aws_cloudwatch_log_group" "node_use1" {
  for_each = toset(["vault", "consul", "nomad", "boundary", "sessions"])

  name              = local.log_groups.use1[each.key]
  retention_in_days = 90
  kms_key_id        = module.kms_audit_use1.arn
}

resource "aws_cloudwatch_log_group" "node_usw2" {
  provider = aws.west
  for_each = toset(["vault", "consul", "nomad", "boundary", "sessions"])

  name              = local.log_groups.usw2[each.key]
  retention_in_days = 90
  kms_key_id        = module.kms_audit_usw2.arn
}

resource "aws_cloudwatch_log_group" "cloudtrail" {
  name              = local.log_groups.use1.cloudtrail
  retention_in_days = 365
  kms_key_id        = module.kms_audit_use1.arn
}

resource "aws_iam_role" "cloudtrail" {
  name = "${var.name_prefix}-cloudtrail-logs"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "cloudtrail.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "cloudtrail" {
  name = "write"
  role = aws_iam_role.cloudtrail.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "logs:CreateLogStream",
        "logs:PutLogEvents",
      ]
      Resource = "${aws_cloudwatch_log_group.cloudtrail.arn}:*"
    }]
  })
}

resource "aws_cloudtrail" "management" {
  name                          = local.cloudtrail_name
  s3_bucket_name                = module.cloudtrail.id
  kms_key_id                    = module.kms_audit_use1.arn
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true
  enable_logging                = true
  cloud_watch_logs_group_arn    = "${aws_cloudwatch_log_group.cloudtrail.arn}:*"
  cloud_watch_logs_role_arn     = aws_iam_role.cloudtrail.arn

  depends_on = [aws_iam_role_policy.cloudtrail]
}

resource "aws_iam_role" "config" {
  name = "${var.name_prefix}-config"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "config.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "config" {
  role       = aws_iam_role.config.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWS_ConfigRole"
}

resource "aws_iam_role_policy" "config_kms" {
  name = "audit-key"
  role = aws_iam_role.config.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:GenerateDataKey",
          "kms:DescribeKey",
        ]
        Resource = [
          module.kms_audit_use1.arn,
          module.kms_audit_usw2.arn,
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:GetBucketAcl",
        ]
        Resource = [
          module.config_use1.arn,
          "${module.config_use1.arn}/*",
          module.config_usw2.arn,
          "${module.config_usw2.arn}/*",
        ]
      },
    ]
  })
}

resource "aws_config_configuration_recorder" "primary" {
  name     = var.name_prefix
  role_arn = aws_iam_role.config.arn

  recording_group {
    all_supported                 = true
    include_global_resource_types = true
  }
}

resource "aws_config_configuration_recorder" "secondary" {
  provider = aws.west
  name     = var.name_prefix
  role_arn = aws_iam_role.config.arn

  recording_group {
    all_supported                 = true
    include_global_resource_types = false
  }
}

resource "aws_config_delivery_channel" "primary" {
  name           = var.name_prefix
  s3_bucket_name = module.config_use1.id
  depends_on     = [aws_config_configuration_recorder.primary]
}

resource "aws_config_delivery_channel" "secondary" {
  provider       = aws.west
  name           = var.name_prefix
  s3_bucket_name = module.config_usw2.id
  depends_on     = [aws_config_configuration_recorder.secondary]
}

resource "aws_config_configuration_recorder_status" "primary" {
  name       = aws_config_configuration_recorder.primary.name
  is_enabled = true
  depends_on = [aws_config_delivery_channel.primary]
}

resource "aws_config_configuration_recorder_status" "secondary" {
  provider   = aws.west
  name       = aws_config_configuration_recorder.secondary.name
  is_enabled = true
  depends_on = [aws_config_delivery_channel.secondary]
}

locals {
  config_rules_regional = {
    S3_BUCKET_PUBLIC_READ_PROHIBITED         = "s3-bucket-public-read-prohibited"
    S3_BUCKET_SERVER_SIDE_ENCRYPTION_ENABLED = "s3-bucket-server-side-encryption-enabled"
    ENCRYPTED_VOLUMES                        = "encrypted-volumes"
    RDS_STORAGE_ENCRYPTED                    = "rds-storage-encrypted"
    VPC_FLOW_LOGS_ENABLED                    = "vpc-flow-logs-enabled"
    INCOMING_SSH_DISABLED                    = "restricted-ssh"
    RDS_SNAPSHOT_ENCRYPTED                   = "rds-snapshot-encrypted"
  }

  config_rules_global = {
    IAM_PASSWORD_POLICY = "iam-password-policy"
    CLOUD_TRAIL_ENABLED = "cloud-trail-enabled"
  }
}

resource "aws_config_config_rule" "primary_regional" {
  for_each = local.config_rules_regional
  name     = each.value

  source {
    owner             = "AWS"
    source_identifier = each.key
  }

  depends_on = [aws_config_configuration_recorder_status.primary]
}

resource "aws_config_config_rule" "primary_global" {
  for_each = local.config_rules_global
  name     = each.value

  source {
    owner             = "AWS"
    source_identifier = each.key
  }

  depends_on = [aws_config_configuration_recorder_status.primary]
}

resource "aws_config_config_rule" "secondary_regional" {
  provider = aws.west
  for_each = local.config_rules_regional
  name     = each.value

  source {
    owner             = "AWS"
    source_identifier = each.key
  }

  depends_on = [aws_config_configuration_recorder_status.secondary]
}

resource "aws_guardduty_detector" "primary" {
  enable                       = true
  finding_publishing_frequency = "FIFTEEN_MINUTES"
}

resource "aws_guardduty_detector" "secondary" {
  provider                     = aws.west
  enable                       = true
  finding_publishing_frequency = "FIFTEEN_MINUTES"
}

locals {
  guardduty_features = toset([
    "S3_DATA_EVENTS",
    "EBS_MALWARE_PROTECTION",
    "RDS_LOGIN_EVENTS",
    "LAMBDA_NETWORK_LOGS",
  ])
}

resource "aws_guardduty_detector_feature" "primary" {
  for_each    = local.guardduty_features
  detector_id = aws_guardduty_detector.primary.id
  name        = each.value
  status      = "ENABLED"
}

resource "aws_guardduty_detector_feature" "secondary" {
  provider    = aws.west
  for_each    = local.guardduty_features
  detector_id = aws_guardduty_detector.secondary.id
  name        = each.value
  status      = "ENABLED"
}

resource "aws_securityhub_account" "primary" {}

resource "aws_securityhub_account" "secondary" {
  provider = aws.west
}

resource "aws_securityhub_standards_subscription" "primary" {
  for_each = {
    fsbp = "standards/aws-foundational-security-best-practices/v/1.0.0"
    cis  = "standards/cis-aws-foundations-benchmark/v/3.0.0"
    pci  = "standards/pci-dss/v/4.0.1"
  }

  standards_arn = "arn:aws:securityhub:${data.aws_region.primary.region}::${each.value}"
  depends_on    = [aws_securityhub_account.primary]
}

resource "aws_securityhub_standards_subscription" "secondary" {
  provider = aws.west
  for_each = {
    fsbp = "standards/aws-foundational-security-best-practices/v/1.0.0"
    cis  = "standards/cis-aws-foundations-benchmark/v/3.0.0"
    pci  = "standards/pci-dss/v/4.0.1"
  }

  standards_arn = "arn:aws:securityhub:${data.aws_region.secondary.region}::${each.value}"
  depends_on    = [aws_securityhub_account.secondary]
}

resource "aws_kms_key" "alarms" {
  description             = "SNS topics for security and health alarms."
  deletion_window_in_days = 30
  enable_key_rotation     = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "EnableIAMPolicies"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "AllowPublishers"
        Effect    = "Allow"
        Principal = { Service = ["sns.amazonaws.com", "events.amazonaws.com", "cloudwatch.amazonaws.com"] }
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"]
        Resource  = "*"
        Condition = {
          StringEquals = { "aws:SourceAccount" = local.account_id }
        }
      },
    ]
  })
}

resource "aws_kms_key" "alarms_west" {
  provider                = aws.west
  description             = "SNS topics for security and health alarms in us-west-2."
  deletion_window_in_days = 30
  enable_key_rotation     = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "EnableIAMPolicies"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "AllowPublishers"
        Effect    = "Allow"
        Principal = { Service = ["sns.amazonaws.com", "events.amazonaws.com", "cloudwatch.amazonaws.com"] }
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"]
        Resource  = "*"
        Condition = {
          StringEquals = { "aws:SourceAccount" = local.account_id }
        }
      },
    ]
  })
}

resource "aws_sns_topic" "alarms" {
  name              = "${var.name_prefix}-alarms"
  kms_master_key_id = aws_kms_key.alarms.arn
}

resource "aws_sns_topic" "alarms_west" {
  provider          = aws.west
  name              = "${var.name_prefix}-alarms"
  kms_master_key_id = aws_kms_key.alarms_west.arn
}

resource "aws_sns_topic_policy" "alarms" {
  arn = aws_sns_topic.alarms.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowPublishers"
      Effect    = "Allow"
      Principal = { Service = ["events.amazonaws.com", "cloudwatch.amazonaws.com"] }
      Action    = "sns:Publish"
      Resource  = aws_sns_topic.alarms.arn
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.account_id }
      }
    }]
  })
}

resource "aws_sns_topic_policy" "alarms_west" {
  provider = aws.west
  arn      = aws_sns_topic.alarms_west.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowPublishers"
      Effect    = "Allow"
      Principal = { Service = ["events.amazonaws.com", "cloudwatch.amazonaws.com"] }
      Action    = "sns:Publish"
      Resource  = aws_sns_topic.alarms_west.arn
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.account_id }
      }
    }]
  })
}

resource "aws_sns_topic_subscription" "alarms" {
  count     = var.alarm_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

resource "aws_sns_topic_subscription" "alarms_west" {
  provider  = aws.west
  count     = var.alarm_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alarms_west.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

resource "aws_cloudwatch_event_rule" "guardduty" {
  name = "${var.name_prefix}-guardduty"
  event_pattern = jsonencode({
    source      = ["aws.guardduty"]
    detail-type = ["GuardDuty Finding"]
  })
}

resource "aws_cloudwatch_event_rule" "guardduty_west" {
  provider = aws.west
  name     = "${var.name_prefix}-guardduty"
  event_pattern = jsonencode({
    source      = ["aws.guardduty"]
    detail-type = ["GuardDuty Finding"]
  })
}

resource "aws_cloudwatch_event_target" "guardduty" {
  rule      = aws_cloudwatch_event_rule.guardduty.name
  target_id = "alarms"
  arn       = aws_sns_topic.alarms.arn
}

resource "aws_cloudwatch_event_target" "guardduty_west" {
  provider  = aws.west
  rule      = aws_cloudwatch_event_rule.guardduty_west.name
  target_id = "alarms"
  arn       = aws_sns_topic.alarms_west.arn
}

resource "aws_cloudwatch_metric_alarm" "aurora_cpu" {
  alarm_name          = "${var.name_prefix}-boundary-use1-cpu"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 3
  metric_name         = "CPUUtilization"
  namespace           = "AWS/RDS"
  period              = 300
  statistic           = "Average"
  threshold           = 80
  alarm_description   = "Boundary database writer CPU above 80 percent for 15 minutes."
  alarm_actions       = [aws_sns_topic.alarms.arn]

  dimensions = {
    DBClusterIdentifier = aws_rds_cluster.primary.cluster_identifier
  }
}

resource "aws_ssm_document" "session" {
  name            = "SSM-SessionManagerRunShell"
  document_type   = "Session"
  document_format = "JSON"

  content = jsonencode({
    schemaVersion = "1.0"
    description   = "Session Manager logging for us-east-1."
    sessionType   = "Standard_Stream"
    inputs = {
      cloudWatchLogGroupName      = aws_cloudwatch_log_group.node_use1["sessions"].name
      cloudWatchEncryptionEnabled = true
      cloudWatchStreamingEnabled  = true
      kmsKeyId                    = module.kms_audit_use1.arn
      idleSessionTimeout          = "20"
      maxSessionDuration          = "60"
      runAsEnabled                = false
      shellProfile                = { linux = "" }
    }
  })
}

resource "aws_ssm_document" "session_west" {
  provider        = aws.west
  name            = "SSM-SessionManagerRunShell"
  document_type   = "Session"
  document_format = "JSON"

  content = jsonencode({
    schemaVersion = "1.0"
    description   = "Session Manager logging for us-west-2."
    sessionType   = "Standard_Stream"
    inputs = {
      cloudWatchLogGroupName      = aws_cloudwatch_log_group.node_usw2["sessions"].name
      cloudWatchEncryptionEnabled = true
      cloudWatchStreamingEnabled  = true
      kmsKeyId                    = module.kms_audit_usw2.arn
      idleSessionTimeout          = "20"
      maxSessionDuration          = "60"
      runAsEnabled                = false
      shellProfile                = { linux = "" }
    }
  })
}
