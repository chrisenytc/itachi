# =============================================================================
# Network module — inputs
# =============================================================================
# The module builds one Region: a /16 VPC, three public subnets, three private
# subnets, one NAT gateway per Availability Zone, stateless NACLs that actually
# allow return traffic, gateway and interface endpoints, and flow logs.
#
# Three Availability Zones are required. A Raft quorum of three nodes placed
# in two zones puts the majority in one zone, so one zone failure takes the
# control plane down. Do not drop back to two zones to save a NAT gateway.
#
# Subnets are keyed by AZ name (for_each), not by count. Inserting an AZ with
# count renumbers every subnet and forces replacement. for_each does not.
#
# peer_cidr is the other Region's VPC. It is a static string, not a module
# output, so the two network modules do not depend on each other. The Transit
# Gateway routes are added by the root module.

variable "name_prefix" {
  type        = string
  description = "Prefix for resource names. The root module passes name_prefix."
  default     = "itachi"
}

variable "name" {
  type        = string
  description = "Short Region label used in names. Example: use1."
}

variable "vpc_cidr" {
  type        = string
  description = "VPC IPv4 CIDR. Changing this replaces the VPC and everything in it."
}

variable "azs" {
  type        = list(string)
  description = "Exactly three Availability Zone names, in the same order as the subnet lists."

  validation {
    condition     = length(var.azs) == 3
    error_message = "Provide exactly three Availability Zones so a three-node Raft group can place one voter in each."
  }
}

variable "public_subnets" {
  type        = list(string)
  description = "Three public subnet CIDRs, one per AZ. These hold NAT gateways and load balancers only."

  validation {
    condition     = length(var.public_subnets) == 3
    error_message = "Provide one public CIDR per Availability Zone."
  }
}

variable "private_subnets" {
  type        = list(string)
  description = "Three private subnet CIDRs, one per AZ. Instances and databases go here and do not receive public IPs."

  validation {
    condition     = length(var.private_subnets) == 3
    error_message = "Provide one private CIDR per Availability Zone."
  }
}

variable "peer_cidr" {
  type        = string
  description = "The other Region's VPC CIDR. Used only for NACL rules. Routing is attached by the root module."
}

variable "flow_log_bucket_arn" {
  type        = string
  description = "S3 bucket ARN for long-term VPC Flow Logs. The bucket policy must already allow delivery.logs.amazonaws.com."
}

variable "flow_log_kms_key_arn" {
  type        = string
  description = "CMK for the short-term CloudWatch copy of the flow logs. The key policy must allow logs in this Region."
}
