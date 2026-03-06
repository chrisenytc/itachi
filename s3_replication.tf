# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - S3 REPLICATION IAM
# ==============================================================================
# Defines the strict explicit IAM mapping for orchestrating Cross-Region
# Replication (CRR) natively across S3 storage without relying on AWS defaults.
# ==============================================================================

resource "aws_iam_role" "s3_replication" {
  name = "enytc-s3-replication-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "s3.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "s3_replication_policy" {
  name = "enytc-s3-replication-policy"
  role = aws_iam_role.s3_replication.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = [
          "s3:GetReplicationConfiguration",
          "s3:ListBucket"
        ]
        Effect = "Allow"
        Resource = [
          aws_s3_bucket.hashistack_backups.arn,
          aws_s3_bucket.hashistack_backups_replica.arn,
          aws_s3_bucket.hashistack_backups_logs.arn,
          aws_s3_bucket.hashistack_backups_logs_replica.arn,
          aws_s3_bucket.logs_secondary.arn,
          aws_s3_bucket.logs_secondary_replica.arn,
          aws_s3_bucket.hashistack_backups_logs_tier2.arn
        ]
      },
      {
        Action = [
          "s3:GetObjectVersionForReplication",
          "s3:GetObjectVersionAcl",
          "s3:GetObjectVersionTagging"
        ]
        Effect = "Allow"
        Resource = [
          "${aws_s3_bucket.hashistack_backups.arn}/*",
          "${aws_s3_bucket.hashistack_backups_replica.arn}/*",
          "${aws_s3_bucket.hashistack_backups_logs.arn}/*",
          "${aws_s3_bucket.hashistack_backups_logs_replica.arn}/*",
          "${aws_s3_bucket.logs_secondary.arn}/*",
          "${aws_s3_bucket.logs_secondary_replica.arn}/*",
          "${aws_s3_bucket.hashistack_backups_logs_tier2.arn}/*"
        ]
      },
      {
        Action = [
          "s3:ReplicateObject",
          "s3:ReplicateDelete",
          "s3:ReplicateTags"
        ]
        Effect = "Allow"
        Resource = [
          "${aws_s3_bucket.hashistack_backups.arn}/*",
          "${aws_s3_bucket.hashistack_backups_replica.arn}/*",
          "${aws_s3_bucket.hashistack_backups_logs.arn}/*",
          "${aws_s3_bucket.hashistack_backups_logs_replica.arn}/*",
          "${aws_s3_bucket.logs_secondary.arn}/*",
          "${aws_s3_bucket.logs_secondary_replica.arn}/*",
          "${aws_s3_bucket.hashistack_backups_logs_tier2.arn}/*"
        ]
      }
    ]
  })
}
