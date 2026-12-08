# =============================================================================
# Hardened S3 bucket — outputs
# =============================================================================

output "id" {
  description = "Bucket name. Use this for logging targets and replication configuration."
  value       = aws_s3_bucket.this.id
}

output "arn" {
  description = "Bucket ARN. Use this in IAM policies. Append /* yourself for object-level actions. Depends on versioning so a replication rule that targets this bucket is not created before the destination can accept it."
  value       = aws_s3_bucket.this.arn
  depends_on  = [aws_s3_bucket_versioning.this, aws_s3_bucket_object_lock_configuration.this]
}

output "regional_domain_name" {
  description = "Regional domain name. Required by a small number of AWS log destinations."
  value       = aws_s3_bucket.this.bucket_regional_domain_name
}
