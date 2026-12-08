# =============================================================================
# Compute module — inputs
# =============================================================================
# One Auto Scaling group: either the fixed three-node control plane, or a
# data-plane pool. The control plane passes min = max = desired = 3 and does
# not enable target tracking. Raft membership is not an autoscaling problem.
# Adding a fourth server without a careful peer join splits or stalls quorum.
#
# Launch template version is the Terraform-managed latest_version, not the
# string "$Latest". "$Latest" is not in state, so Terraform cannot tell you
# which build the group is running and will not roll instances when the
# template changes.
#
# desired_capacity is ignored after create. Target tracking (clients) and a
# human scaling the group must not be reset on the next apply. min and max
# are still enforced. For servers, min and max are equal, so the group cannot
# drift off the quorum size.
#
# User data must not contain secrets. Pass secret ARNs. The instance role
# reads the values at boot. User data is visible to anyone with
# ec2:DescribeInstanceAttribute and is copied into Terraform state.

variable "name" {
  type        = string
  description = "Stable Auto Scaling group name. Example: itachi-use1-servers."
}

variable "ami_id" {
  type        = string
  description = "AMI in this Region. An AMI id from another Region will fail at launch."

  validation {
    condition     = can(regex("^ami-", var.ami_id))
    error_message = "ami_id must be an AMI id."
  }
}

variable "instance_type" {
  type        = string
  description = "Instance type. Control plane defaults are memory-sized for Vault, Consul, and Nomad together. Do not put that combination on t4g.small."
}

variable "subnet_ids" {
  type        = list(string)
  description = "Private subnets, one per Availability Zone, in stable order."
}

variable "security_group_ids" {
  type        = list(string)
  description = "Security groups attached to the primary network interface."
}

variable "iam_instance_profile" {
  type        = string
  description = "Instance profile name. Servers and clients use different profiles."
}

variable "user_data" {
  type        = string
  description = "Cloud-init script. Must not contain passwords, tokens, or private keys."
}

variable "min_size" {
  type        = number
  description = "Minimum group size."
}

variable "max_size" {
  type        = number
  description = "Maximum group size. For the control plane this equals min_size."
}

variable "desired_capacity" {
  type        = number
  description = "Initial size. Later changes by scaling policies are not overwritten."
}

variable "volume_size" {
  type        = number
  description = "Root volume size in GiB. Encrypted with the CMK passed in."
}

variable "kms_key_arn" {
  type        = string
  description = "CMK for the root volume. The AWS-managed EBS key cannot be restricted by IAM and is not used."
}

variable "target_group_arns" {
  type        = list(string)
  description = "Load balancer target groups to register into. Empty for groups that are not edges."
  default     = []
}

variable "enable_cpu_scaling" {
  type        = bool
  description = "Target-track average CPU. Enable for client pools only."
  default     = false
}

variable "cpu_target" {
  type        = number
  description = "Average CPU percent that target tracking holds. 60 leaves headroom before Raft or the runtime saturates."
  default     = 60
}

variable "health_check_grace_period" {
  type        = number
  description = "Seconds before EC2 health can replace a node. Servers need longer because Raft join is slow."
  default     = 300
}

variable "instance_tags" {
  type        = map(string)
  description = "Tags copied onto instances and volumes. Include ConsulAutoJoin and Role. Do not put secrets here; tags are readable from the instance metadata service."
}
