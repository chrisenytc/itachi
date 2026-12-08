# =============================================================================
# Hardened S3 bucket — inputs
# =============================================================================
# This module is the only way buckets are created in this stack. The previous
# layout copied versioning, encryption, logging, and public-access blocks by
# hand and then contradicted them (force_destroy on audit logs, KMS on ELB
# logs, a bucket logging to itself).
#
# Invariants if you change this module:
# - Public access stays blocked. There is no flag to open it.
# - Versioning stays on. Replication and object lock both require it.
# - TLS is denied at the bucket policy. A caller that uses HTTP is rejected
#   even if their IAM policy allows the object.
# - ELB access logs must use SSE-S3 (kms_key_arn = null). AWS will not write
#   load balancer logs to a bucket whose default encryption is a CMK.
# - force_destroy defaults off. Turning it on for an audit or backup bucket
#   deletes evidence during terraform destroy.
# - Object lock can be enabled only at bucket creation. You cannot add it later
#   without replacing the bucket. Governance mode can be bypassed by an admin
#   (and CloudTrail records that). Compliance mode cannot, so it is not the
#   default: a mistake on day one would be unfixable.

variable "name_prefix" {
  type        = string
  description = "Lowercase prefix. AWS appends a unique suffix. Keep it short; the full name must be under 63 characters."

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,36}$", var.name_prefix))
    error_message = "name_prefix must be lowercase, start with a letter or number, and be at most 37 characters."
  }
}

variable "kms_key_arn" {
  type        = string
  description = "CMK used for SSE-KMS. Leave null for SSE-S3, which is required for ELB access logs and for buckets that only store other buckets' server access logs."
  default     = null
}

variable "access_log_bucket_id" {
  type        = string
  description = "Bucket that receives this bucket's server access logs. Null only for the terminal archive bucket."
  default     = null
}

variable "expiration_days" {
  type        = number
  description = "Days to keep objects. Audit evidence uses 2555 (seven years) so it covers HIPAA's six-year documentation retention and PCI's one-year minimum."
  default     = 2555
}

variable "object_lock" {
  type        = bool
  description = "Enable Object Lock in governance mode for the same number of days as expiration_days. Must be chosen at creation."
  default     = false
}

variable "force_destroy" {
  type        = bool
  description = "Allow terraform destroy to delete objects. Leave false for anything you might need in an investigation."
  default     = false
}

variable "eventbridge" {
  type        = bool
  description = "Send object events to EventBridge so detections can be added without editing the bucket."
  default     = true
}

variable "elb_access_logs" {
  type        = bool
  description = "Grant the load balancer log-delivery service write access. Forces SSE-S3."
  default     = false
}

variable "cloudtrail_trail_name" {
  type        = string
  description = "When set, allow this trail to write CloudTrail log files. Empty means this is not a CloudTrail bucket."
  default     = ""
}

variable "config_delivery" {
  type        = bool
  description = "Allow AWS Config to write configuration snapshots and history."
  default     = false
}

variable "flow_log_delivery" {
  type        = bool
  description = "Allow VPC Flow Logs delivery to write to this bucket."
  default     = false
}

variable "receive_server_access_logs" {
  type        = bool
  description = "Allow the S3 logging service to write server access logs from other buckets in this account."
  default     = false
}

variable "replication_source_role_arns" {
  type        = list(string)
  description = "Replication roles allowed to write replicas into this bucket. Set on destination buckets only."
  default     = []
}

variable "replication" {
  type = object({
    role_arn               = string
    destination_bucket_arn = string
    destination_kms_arn    = optional(string)
  })
  description = "Optional cross-Region replication. Delete markers are not replicated, so a delete in the source does not erase the replica."
  default     = null
}

variable "deny_insecure_transport" {
  type        = bool
  description = "Deny any request that is not TLS. Turn off only if a specific AWS delivery path cannot send the header, which none of the current callers need."
  default     = true
}
