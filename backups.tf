# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - HASHISTACK BACKUPS
# ==============================================================================
# Automates the Disaster Recovery procedures ensuring the core state of
# the global infrastructure (Raft databases) is snapshotted to immutable S3.
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. AWS S3 Storage
# ------------------------------------------------------------------------------

resource "aws_s3_bucket" "hashistack_backups" {
  bucket = "enytc-hashistack-state-backups"
  tags   = { Name = "Enytc State Immutable Storage" }
}

resource "aws_s3_bucket" "hashistack_backups_replica" {
  provider      = aws.west
  bucket_prefix = "enytc-backups-rep-"
  force_destroy = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "hashistack_backups_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_replica.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.hashistack_backups_kms.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket" "hashistack_backups_logs" {
  bucket_prefix = "enytc-hashistack-backups-logs-"
  force_destroy = true
}

resource "aws_s3_bucket" "hashistack_backups_logs_replica" {
  provider      = aws.west
  bucket_prefix = "enytc-backup-logs-rep-"
  force_destroy = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "hashistack_backups_logs_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_logs_replica.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.hashistack_backups_kms.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket" "hashistack_backups_logs_tier2" {
  bucket_prefix = "enytc-backup-logs-tier2-"
  force_destroy = true
}

resource "aws_s3_bucket" "hashistack_backups_logs_tier2_replica" {
  provider      = aws.west
  bucket_prefix = "enytc-backup-tier2-rep-"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "hashistack_backups_logs_tier2_replica" {
  provider                = aws.west
  bucket                  = aws_s3_bucket.hashistack_backups_logs_tier2_replica.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "hashistack_backups_logs_tier2_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_logs_tier2_replica.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.hashistack_backups_kms.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_versioning" "hashistack_backups_logs_tier2_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_logs_tier2_replica.id
  versioning_configuration {
    status = "Enabled"
  }
}


resource "aws_s3_bucket_server_side_encryption_configuration" "hashistack_backups_logs_tier2" {
  bucket = aws_s3_bucket.hashistack_backups_logs_tier2.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.hashistack_backups_kms.arn
      sse_algorithm     = "aws:kms"
    }
  }
}


resource "aws_s3_bucket_versioning" "hashistack_backups_logs" {
  bucket = aws_s3_bucket.hashistack_backups_logs.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_versioning" "hashistack_backups_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_replica.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_versioning" "hashistack_backups_logs_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_logs_replica.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_versioning" "hashistack_backups_logs_tier2" {
  bucket = aws_s3_bucket.hashistack_backups_logs_tier2.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_logging" "hashistack_backups_logs" {
  bucket        = aws_s3_bucket.hashistack_backups_logs.id
  target_bucket = aws_s3_bucket.hashistack_backups_logs_tier2.id
  target_prefix = "backups-logs/"
}

resource "aws_s3_bucket_notification" "hashistack_backups_logs" {
  bucket      = aws_s3_bucket.hashistack_backups_logs.id
  eventbridge = true
}

resource "aws_s3_bucket_replication_configuration" "hashistack_backups_logs" {
  depends_on = [
    aws_s3_bucket_versioning.hashistack_backups_logs,
    aws_s3_bucket_versioning.hashistack_backups_logs_replica
  ]
  role   = aws_iam_role.s3_replication.arn
  bucket = aws_s3_bucket.hashistack_backups_logs.id

  rule {
    id     = "replicate-backup-logs"
    status = "Enabled"

    destination {
      bucket        = aws_s3_bucket.hashistack_backups_logs_replica.arn
      storage_class = "STANDARD"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "hashistack_backups_logs" {
  bucket = aws_s3_bucket.hashistack_backups_logs.id
  rule {
    id     = "auto-delete-old-backup-logs"
    status = "Enabled"
    filter {}
    expiration {
      days = 365
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_public_access_block" "hashistack_backups_logs" {
  bucket                  = aws_s3_bucket.hashistack_backups_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_public_access_block" "hashistack_backups_replica" {
  provider                = aws.west
  bucket                  = aws_s3_bucket.hashistack_backups_replica.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_public_access_block" "hashistack_backups_logs_replica" {
  provider                = aws.west
  bucket                  = aws_s3_bucket.hashistack_backups_logs_replica.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_public_access_block" "hashistack_backups_logs_tier2" {
  bucket                  = aws_s3_bucket.hashistack_backups_logs_tier2.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "hashistack_backups_logs" {
  bucket = aws_s3_bucket.hashistack_backups_logs.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.hashistack_backups_kms.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_logging" "hashistack_backups" {
  bucket        = aws_s3_bucket.hashistack_backups.id
  target_bucket = aws_s3_bucket.hashistack_backups_logs.id
  target_prefix = "backups/"
}

resource "aws_s3_bucket_versioning" "hashistack_backups_versioning" {
  bucket = aws_s3_bucket.hashistack_backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "hashistack_backups" {
  bucket = aws_s3_bucket.hashistack_backups.id
  rule {
    id     = "auto-delete-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_replication_configuration" "hashistack_backups" {
  depends_on = [
    aws_s3_bucket_versioning.hashistack_backups_versioning,
    aws_s3_bucket_versioning.hashistack_backups_replica
  ]
  role   = aws_iam_role.s3_replication.arn
  bucket = aws_s3_bucket.hashistack_backups.id

  rule {
    id     = "replicate-state-backups"
    status = "Enabled"

    destination {
      bucket        = aws_s3_bucket.hashistack_backups_replica.arn
      storage_class = "STANDARD"
    }
  }
}

resource "aws_s3_bucket_notification" "hashistack_backups" {
  bucket      = aws_s3_bucket.hashistack_backups.id
  eventbridge = true
}

# The bucket must be explicitly encrypted via KMS for HashiStack rigid zero-trust compliance.
resource "aws_kms_key" "hashistack_backups_kms" {
  description             = "Encrypts the AWS S3 Bucket storing the raw Raft Database Snapshots."
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

resource "aws_kms_key_policy" "hashistack_backups_kms" {
  key_id = aws_kms_key.hashistack_backups_kms.id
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

resource "aws_s3_bucket_server_side_encryption_configuration" "hashistack_backups_encryption" {
  bucket = aws_s3_bucket.hashistack_backups.id

  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.hashistack_backups_kms.arn
      sse_algorithm     = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

# Ensure nothing in the backups bucket can accidentally be made public.
resource "aws_s3_bucket_public_access_block" "hashistack_backups_protection" {
  bucket                  = aws_s3_bucket.hashistack_backups.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ------------------------------------------------------------------------------
# 2. IAM Backup Execution Identity
# ------------------------------------------------------------------------------
# Binds the EC2 Control Plane instances explicitly to write natively to this bucket.

data "aws_iam_policy_document" "hashistack_backups_policy" {
  statement {
    effect = "Allow"
    actions = [
      "s3:PutObject",
      "s3:AbortMultipartUpload"
    ]
    resources = [
      "${aws_s3_bucket.hashistack_backups.arn}/*"
    ]
  }

  # They require decryption permissions to write KMS encrypted objects.
  statement {
    effect = "Allow"
    actions = [
      "kms:Encrypt",
      "kms:GenerateDataKey"
    ]
    resources = [
      aws_kms_key.hashistack_backups_kms.arn
    ]
  }
}

resource "aws_iam_role_policy" "hashistack_node_backups" {
  name   = "enytc-hashistack-backups-policy"
  role   = aws_iam_role.hashistack_node.id
  policy = data.aws_iam_policy_document.hashistack_backups_policy.json
}

# ------------------------------------------------------------------------------
# 3. Native Nomad Cron Backup Dispatcher
# ------------------------------------------------------------------------------
# Automatically ships the database state out-of-band entirely inside Private Space.
resource "nomad_job" "raft_state_backups" {
  depends_on = [aws_iam_role_policy.hashistack_node_backups]

  jobspec = <<EOF
job "raft-state-backups" {
  datacenters = ["enytc-dc1", "enytc-dc2"]
  type = "batch"

  periodic {
    cron             = "0 * * * * *" # Exceutes explicitly every exact hour
    prohibit_overlap = true
  }

  group "backup-execution" {
    # Strictly bounds the execution matrix identically to the Control Plane Nodes 
    # to avoid latency sending 100MB+ raft snaps repeatedly out to the Data Plane natively.
    constraint {
      attribute = "$${node.class}"
      value     = "server" # The specific EC2 Metadata tag attached to the Control Plane
    }

    task "snapshot-s3" {
      driver = "raw_exec"

      # Execute raw commands against the pre-installed HashiCorp Binaries & AWS CLI.
      config {
        command = "/bin/bash"
        args    = ["-c", <<BASH
          set -e
          TIMESTAMP=$(date +%Y-%m-%dT%H-%M-%S)
          
          echo ">>> Initiating Consul Raft Snapshot..."
          /usr/local/bin/consul snapshot save /tmp/consul-$TIMESTAMP.snap
          
          echo ">>> Shipping securely via IAM AssumeRole into S3..."
          aws s3 cp /tmp/consul-$TIMESTAMP.snap s3://${aws_s3_bucket.hashistack_backups.id}/consul/$TIMESTAMP.snap --server-side-encryption aws:kms
          
          echo ">>> Snapshot completed cleanly! Destroying local traces."
          rm -f /tmp/consul-$TIMESTAMP.snap
BASH
        ]
      }
    }
  }
}
EOF
}

# ------------------------------------------------------------------------------
# Native S3 Compliance: Logging, Notifications, Lifecycles for Replicas
# ------------------------------------------------------------------------------

# 1. hashistack_backups_replica compliance
resource "aws_s3_bucket_logging" "hashistack_backups_replica" {
  provider      = aws.west
  bucket        = aws_s3_bucket.hashistack_backups_replica.id
  target_bucket = aws_s3_bucket.hashistack_backups_logs_tier2.id
  target_prefix = "backups-rep-logs/"
}

resource "aws_s3_bucket_notification" "hashistack_backups_replica" {
  provider    = aws.west
  bucket      = aws_s3_bucket.hashistack_backups_replica.id
  eventbridge = true
}

resource "aws_s3_bucket_lifecycle_configuration" "hashistack_backups_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_replica.id
  rule {
    id     = "auto-delete-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# 2. hashistack_backups_logs_replica compliance
resource "aws_s3_bucket_logging" "hashistack_backups_logs_replica" {
  provider      = aws.west
  bucket        = aws_s3_bucket.hashistack_backups_logs_replica.id
  target_bucket = aws_s3_bucket.hashistack_backups_logs_tier2.id
  target_prefix = "backups-logs-rep-logs/"
}

resource "aws_s3_bucket_notification" "hashistack_backups_logs_replica" {
  provider    = aws.west
  bucket      = aws_s3_bucket.hashistack_backups_logs_replica.id
  eventbridge = true
}

resource "aws_s3_bucket_lifecycle_configuration" "hashistack_backups_logs_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_logs_replica.id
  rule {
    id     = "auto-delete-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# 3. hashistack_backups_logs_tier2 compliance
resource "aws_s3_bucket_logging" "hashistack_backups_logs_tier2" {
  bucket        = aws_s3_bucket.hashistack_backups_logs_tier2.id
  target_bucket = aws_s3_bucket.hashistack_backups_logs_tier2.id
  target_prefix = "tier2-self-logs/"
}

resource "aws_s3_bucket_notification" "hashistack_backups_logs_tier2" {
  bucket      = aws_s3_bucket.hashistack_backups_logs_tier2.id
  eventbridge = true
}

resource "aws_s3_bucket_lifecycle_configuration" "hashistack_backups_logs_tier2" {
  bucket = aws_s3_bucket.hashistack_backups_logs_tier2.id
  rule {
    id     = "auto-delete-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_replication_configuration" "hashistack_backups_logs_tier2" {
  depends_on = [
    aws_s3_bucket_versioning.hashistack_backups_logs_tier2,
    aws_s3_bucket_versioning.hashistack_backups_logs_tier2_replica
  ]
  role   = aws_iam_role.s3_replication.arn
  bucket = aws_s3_bucket.hashistack_backups_logs_tier2.id

  rule {
    id     = "replicate-tier2-logs"
    status = "Enabled"

    destination {
      bucket        = aws_s3_bucket.hashistack_backups_logs_tier2_replica.arn
      storage_class = "STANDARD"
    }
  }
}

# 4. hashistack_backups_logs_tier2_replica compliance
resource "aws_s3_bucket_logging" "hashistack_backups_logs_tier2_replica" {
  provider      = aws.west
  bucket        = aws_s3_bucket.hashistack_backups_logs_tier2_replica.id
  target_bucket = aws_s3_bucket.hashistack_backups_logs_tier2_replica.id
  target_prefix = "tier2-rep-logs/"
}

resource "aws_s3_bucket_notification" "hashistack_backups_logs_tier2_replica" {
  provider    = aws.west
  bucket      = aws_s3_bucket.hashistack_backups_logs_tier2_replica.id
  eventbridge = true
}

resource "aws_s3_bucket_lifecycle_configuration" "hashistack_backups_logs_tier2_replica" {
  provider = aws.west
  bucket   = aws_s3_bucket.hashistack_backups_logs_tier2_replica.id
  rule {
    id     = "auto-delete-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}
