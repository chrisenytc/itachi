# =============================================================================
# KMS key module — outputs
# =============================================================================
# Pass `arn` into resources that encrypt data. Pass `id` only when an API
# specifically wants the key id. Boundary and Vault should receive the ARN:
# the ARN carries the Region, so a worker in us-west-2 calls the replica
# instead of reaching across to us-east-1.

output "arn" {
  description = "Key ARN. Use this for resource encryption and IAM policies."
  value       = aws_kms_key.this.arn
}

output "id" {
  description = "Key id, without the account or Region."
  value       = aws_kms_key.this.key_id
}

output "alias" {
  description = "Alias name, including the alias/ prefix."
  value       = aws_kms_alias.this.name
}

output "policy" {
  description = "Rendered key policy. Reuse it on a multi-Region replica only when the Region embedded in the policy is updated."
  value       = aws_kms_key.this.policy
}
