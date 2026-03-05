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

resource "aws_s3_bucket_versioning" "hashistack_backups_versioning" {
  bucket = aws_s3_bucket.hashistack_backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

# The bucket must be explicitly encrypted via KMS for HashiStack rigid zero-trust compliance.
resource "aws_kms_key" "hashistack_backups_kms" {
  description             = "Encrypts the AWS S3 Bucket storing the raw Raft Database Snapshots."
  deletion_window_in_days = 7
  enable_key_rotation     = true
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
  depends_on = [ aws_iam_role_policy.hashistack_node_backups ]
  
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
