# =============================================================================
# KMS key module — inputs
# =============================================================================
# One customer-managed key per data domain (audit, database, disks, secrets).
# Splitting keys limits the blast radius: a grant that can decrypt backups
# cannot decrypt the database, and the other way around.
#
# The account root statement is required. Without it, IAM policies cannot
# grant use of the key, and you can lock yourself out. Least privilege is
# enforced on the IAM roles that call KMS, plus the service principals below.
# Do not replace the root statement with a single person; that person becomes
# a single point of failure for every encrypted resource.
#
# deletion_window_in_days is 30, not 7. Seven days is the AWS minimum and is
# too short to notice an accidental scheduled deletion. Rotation is annual
# and automatic; ciphertext keeps working because AWS stores key versions.
#
# Changing the key on an existing resource usually forces replacement
# (new volume, new bucket encryption, new database). Plan that as a
# migration, not an in-place edit.

variable "name_prefix" {
  type        = string
  description = "Prefix for the key alias. The root module passes name_prefix."
  default     = "itachi"
}

variable "name" {
  type        = string
  description = "Short name used in the alias and tags. Example: audit-use1."
}

variable "description" {
  type        = string
  description = "Shown in the KMS console. State what the key encrypts and which region it lives in."
}

variable "allow_cloudwatch_logs" {
  type        = bool
  description = "Let CloudWatch Logs in this region use the key. Required for encrypted log groups."
  default     = false
}

variable "allow_cloudtrail" {
  type        = bool
  description = "Let CloudTrail encrypt log files with this key."
  default     = false
}

variable "allow_s3" {
  type        = bool
  description = "Let S3 use the key for default bucket encryption and replication."
  default     = false
}

variable "allow_secretsmanager" {
  type        = bool
  description = "Let Secrets Manager use the key for secret values."
  default     = false
}

variable "allow_rds" {
  type        = bool
  description = "Let RDS attach the key to a cluster. CreateGrant is required or cluster creation fails."
  default     = false
}

variable "allow_backup" {
  type        = bool
  description = "Let AWS Backup copy and restore resources encrypted with this key."
  default     = false
}

variable "allow_autoscaling" {
  type        = bool
  description = "Let the EC2 Auto Scaling service-linked role encrypt EBS volumes at launch. Without this, encrypted launch templates fail."
  default     = false
}

variable "multi_region" {
  type        = bool
  description = "Create a multi-Region primary key. Use only when both Regions must share key material, which Boundary worker-auth requires. Independent systems (Vault seal, RDS) should use separate regional keys."
  default     = false
}
