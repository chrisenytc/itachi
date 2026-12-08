# =============================================================================
# Hardened S3 bucket
# =============================================================================
# Layout of the resources below matches the order AWS requires:
# bucket (with object lock flag if used) -> ownership -> public access block
# -> versioning -> encryption -> logging -> lifecycle -> policy -> replication.
#
# Replication of KMS objects is a separate destination block. Without
# source_selection_criteria and replica_kms_key_id, AWS silently skips every
# encrypted object. The previous replication configuration did that, and it
# also pointed replica buckets at a KMS key in the wrong Region.
#
# Server access logs are not written to the same bucket. Self-logging either
# fails or creates a recursive cost loop. The terminal archive bucket is the
# one place logging stops, and that exception is explicit at the call site.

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
  trail_arn  = "arn:aws:cloudtrail:${local.region}:${local.account_id}:trail/${var.cloudtrail_trail_name}"

  tls_statement = var.deny_insecure_transport ? [{
    Sid       = "DenyInsecureTransport"
    Effect    = "Deny"
    Principal = "*"
    Action    = "s3:*"
    Resource = [
      aws_s3_bucket.this.arn,
      "${aws_s3_bucket.this.arn}/*",
    ]
    Condition = {
      Bool = {
        "aws:SecureTransport" = "false"
      }
    }
  }] : []

  elb_statements = var.elb_access_logs ? [
    {
      Sid       = "ELBLogDeliveryAcl"
      Effect    = "Allow"
      Principal = { Service = "logdelivery.elasticloadbalancing.amazonaws.com" }
      Action    = "s3:GetBucketAcl"
      Resource  = aws_s3_bucket.this.arn
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
        }
      }
    },
    {
      Sid       = "ELBLogDeliveryWrite"
      Effect    = "Allow"
      Principal = { Service = "logdelivery.elasticloadbalancing.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.this.arn}/*"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
        }
      }
    },
  ] : []

  cloudtrail_statements = var.cloudtrail_trail_name != "" ? [
    {
      Sid       = "CloudTrailAclCheck"
      Effect    = "Allow"
      Principal = { Service = "cloudtrail.amazonaws.com" }
      Action    = "s3:GetBucketAcl"
      Resource  = aws_s3_bucket.this.arn
      Condition = {
        StringEquals = {
          "aws:SourceArn" = local.trail_arn
        }
      }
    },
    {
      Sid       = "CloudTrailWrite"
      Effect    = "Allow"
      Principal = { Service = "cloudtrail.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.this.arn}/AWSLogs/${local.account_id}/*"
      Condition = {
        StringEquals = {
          "aws:SourceArn" = local.trail_arn
          "s3:x-amz-acl"  = "bucket-owner-full-control"
        }
      }
    },
  ] : []

  config_statements = var.config_delivery ? [
    {
      Sid       = "ConfigBucketAcl"
      Effect    = "Allow"
      Principal = { Service = "config.amazonaws.com" }
      Action    = "s3:GetBucketAcl"
      Resource  = aws_s3_bucket.this.arn
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
        }
      }
    },
    {
      Sid       = "ConfigBucketWrite"
      Effect    = "Allow"
      Principal = { Service = "config.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.this.arn}/AWSLogs/${local.account_id}/Config/*"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
          "s3:x-amz-acl"      = "bucket-owner-full-control"
        }
      }
    },
  ] : []

  flow_statements = var.flow_log_delivery ? [
    {
      Sid       = "FlowLogDeliveryAcl"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = "s3:GetBucketAcl"
      Resource  = aws_s3_bucket.this.arn
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
        }
      }
    },
    {
      Sid       = "FlowLogDeliveryWrite"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.this.arn}/AWSLogs/${local.account_id}/*"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
          "s3:x-amz-acl"      = "bucket-owner-full-control"
        }
      }
    },
  ] : []

  server_access_statements = var.receive_server_access_logs ? [{
    Sid       = "S3ServerAccessLogs"
    Effect    = "Allow"
    Principal = { Service = "logging.s3.amazonaws.com" }
    Action    = "s3:PutObject"
    Resource  = "${aws_s3_bucket.this.arn}/*"
    Condition = {
      StringEquals = {
        "aws:SourceAccount" = local.account_id
      }
    }
  }] : []

  replication_dest_statements = length(var.replication_source_role_arns) == 0 ? [] : [{
    Sid       = "AllowReplicaWrites"
    Effect    = "Allow"
    Principal = { AWS = var.replication_source_role_arns }
    Action = [
      "s3:ReplicateObject",
      "s3:ReplicateTags",
      "s3:ObjectOwnerOverrideToBucketOwner",
      "s3:GetObjectVersionTagging",
    ]
    Resource = "${aws_s3_bucket.this.arn}/*"
  }]
}

resource "aws_s3_bucket" "this" {
  bucket_prefix = var.name_prefix
  force_destroy = var.force_destroy

  object_lock_enabled = var.object_lock

  tags = {
    Name = var.name_prefix
  }

  lifecycle {
    precondition {
      condition     = !(var.elb_access_logs && var.kms_key_arn != null)
      error_message = "ELB access logs cannot be delivered to a bucket whose default encryption is a customer-managed key. Leave kms_key_arn null."
    }
  }
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    # ACLs are disabled. Access is IAM and bucket policy only, which is the
    # current S3 default and the only model that stays reviewable.
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket                  = aws_s3_bucket.this.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.kms_key_arn == null ? "AES256" : "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled = var.kms_key_arn != null
  }
}

resource "aws_s3_bucket_logging" "this" {
  count = var.access_log_bucket_id == null ? 0 : 1

  bucket        = aws_s3_bucket.this.id
  target_bucket = var.access_log_bucket_id
  target_prefix = "${aws_s3_bucket.this.id}/"
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    id     = "retain-and-abort"
    status = "Enabled"

    filter {}

    expiration {
      days = var.expiration_days
    }

    noncurrent_version_expiration {
      noncurrent_days = var.expiration_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_object_lock_configuration" "this" {
  count = var.object_lock ? 1 : 0

  bucket = aws_s3_bucket.this.id

  rule {
    default_retention {
      mode = "GOVERNANCE"
      days = var.expiration_days
    }
  }
}

resource "aws_s3_bucket_notification" "this" {
  count = var.eventbridge ? 1 : 0

  bucket      = aws_s3_bucket.this.id
  eventbridge = true
}

resource "aws_s3_bucket_policy" "this" {
  bucket = aws_s3_bucket.this.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      local.tls_statement,
      local.elb_statements,
      local.cloudtrail_statements,
      local.config_statements,
      local.flow_statements,
      local.server_access_statements,
      local.replication_dest_statements,
    )
  })

  depends_on = [aws_s3_bucket_public_access_block.this]
}

resource "aws_s3_bucket_replication_configuration" "this" {
  count = var.replication == null ? 0 : 1

  bucket = aws_s3_bucket.this.id
  role   = var.replication.role_arn

  rule {
    id     = "cross-region"
    status = "Enabled"

    filter {}

    # A delete in the source must not erase the copy. Versioning keeps the
    # prior generations; leaving delete-marker replication off keeps them in
    # the other Region as well.
    delete_marker_replication {
      status = "Disabled"
    }

    destination {
      bucket        = var.replication.destination_bucket_arn
      storage_class = "STANDARD"

      dynamic "encryption_configuration" {
        for_each = var.replication.destination_kms_arn == null ? toset([]) : toset([var.replication.destination_kms_arn])
        content {
          replica_kms_key_id = encryption_configuration.value
        }
      }
    }

    dynamic "source_selection_criteria" {
      for_each = var.replication.destination_kms_arn == null ? toset([]) : toset(["kms"])
      content {
        sse_kms_encrypted_objects {
          status = "Enabled"
        }
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}
