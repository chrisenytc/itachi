# =============================================================================
# Regional edge — inputs
# =============================================================================
# One module call per Region, with that Region's provider. A for_each across
# Regions cannot set the provider per instance, and a load balancer created
# with the default provider lands in us-east-1 even if its name says usw2.
#
# controllers is true only in the Region that runs Boundary controllers.
# The API listener (9200) and the internal worker-facing listener (9201)
# exist only there. The other Region still has the public worker listener
# (9202) so an operator can reach an ingress worker during a regional test,
# but that worker dials the primary cluster over the Transit Gateway.

variable "name_prefix" {
  type        = string
  description = "Prefix for resource names. The root module passes name_prefix. Load balancer names are prefix, region label, and a suffix, and must stay within 32 characters."
  default     = "itachi"
}

variable "name" {
  type        = string
  description = "Short Region label, use1 or usw2."
}

variable "vpc_id" {
  type        = string
  description = "VPC for the target groups."
}

variable "public_subnet_ids" {
  type        = list(string)
  description = "Public subnets for the internet-facing load balancers."
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "Private subnets for the internal Boundary cluster load balancer."
}

variable "alb_security_group_id" {
  type        = string
  description = "Security group for the application load balancer."
}

variable "boundary_nlb_security_group_id" {
  type        = string
  description = "Security group for the public Boundary load balancer."
}

variable "boundary_cluster_security_group_id" {
  type        = string
  description = "Security group for the internal Boundary load balancer. Required when controllers is true."
  default     = null
}

variable "log_bucket_id" {
  type        = string
  description = "SSE-S3 bucket that receives load balancer access logs."
}

variable "certificate_arn" {
  type        = string
  description = "ACM certificate in this Region."
}

variable "audit_kms_key_arn" {
  type        = string
  description = "CMK for the WAF log group. The key policy must allow logs in this Region."
}

variable "controllers" {
  type        = bool
  description = "Create the controller listeners. True in one Region only."
}
