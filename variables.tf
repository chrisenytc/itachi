# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - VARIABLES
# ==============================================================================
# This file centralizes all dynamically injected variables required to deploy.
# Variables listed here must be supplied at runtime (e.g. via TF_VAR_ or .tfvars).
# ==============================================================================

# ------------------------------------------------------------------------------
# Decoupled Immutable Infrastructure Variables
# ------------------------------------------------------------------------------
# These are explicitly populated out-of-band by the independent Packer workflow
# to enforce strict deployment reproducibility without runtime discovery drift.

variable "server_ami_id" {
  description = "The static Packer AMI ID for the HashiStack Control Plane nodes."
  type        = string
}

variable "client_ami_id" {
  description = "The static Packer AMI ID for the HashiStack Data Plane nodes."
  type        = string
}

# ------------------------------------------------------------------------------
# Autoscaling Configurability (Phase 12)
# ------------------------------------------------------------------------------

variable "server_min_instances" {
  description = "Minimum number of Control Plane servers (MUST BE 3 or 5 for Raft Quorum)."
  type        = number
  default     = 3
}

variable "server_max_instances" {
  description = "Maximum number of Control Plane servers."
  type        = number
  default     = 5
}

variable "client_min_instances" {
  description = "Minimum number of Data Plane workers."
  type        = number
  default     = 3
}

variable "client_max_instances" {
  description = "Maximum number of Data Plane workers allowed to autoscale."
  type        = number
  default     = 10
}

variable "autoscaler_cpu_threshold" {
  description = "Percentage of CPU utilization before Nomad Autoscaler triggers scale-out."
  type        = number
  default     = 80
}

variable "autoscaler_mem_threshold" {
  description = "Percentage of Memory utilization before Nomad Autoscaler triggers scale-out."
  type        = number
  default     = 80
}

# ------------------------------------------------------------------------------
# Boundary OIDC Configuration
# ------------------------------------------------------------------------------
variable "github_oidc_client_id" {
  description = "The OAuth Client ID for GitHub OIDC Boundary integration."
  type        = string
  sensitive   = true
}

variable "github_oidc_client_secret" {
  description = "The OAuth Client Secret for GitHub OIDC Boundary integration."
  type        = string
  sensitive   = true
}
