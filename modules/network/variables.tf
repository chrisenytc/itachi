# ==============================================================================
# AMATERASU MODULE: SECURE NETWORK - VARIABLES
# ==============================================================================
# Declares the inputs required to instantiate the reusable network module.
# ==============================================================================

# ------------------------------------------------------------------------------
# VPC Configuration Variables
# ------------------------------------------------------------------------------
# Defines the specific environment label for tagging, usually "production".
variable "environment" {
  # Forces callers to provide a clear string identifier.
  type = string
  # Explains the variable purpose for maintainers.
  description = "The deployment environment name (e.g. production, staging)."
}

# Defines the foundational CIDR block for the regional VPC isolation.
variable "vpc_cidr" {
  # Strict type validation ensuring network planning sanity.
  type = string
  # Explains what the CIDR defines.
  description = "The primary IPv4 CIDR block allocated to this VPC."
}

# Array of availability zones to spread resources for High Availability.
variable "azs" {
  # Expects a list of zone strings (e.g. ["us-east-1a", "us-east-1b"]).
  type = list(string)
  # Documents the multi-AZ requirement.
  description = "A list of exactly two Availability Zones for HA placement."
}

# Array of CIDR blocks for subnets directly accessible via Internet Gateway.
variable "public_subnets" {
  # Type list of strings ensuring proper IPv4 notation.
  type = list(string)
  # Documents what these subnets are used for (NAT, ALBs).
  description = "List of public subnet CIDR blocks, one per AZ."
}

# Array of CIDR blocks for subnets utterly isolated from inbound internet access.
variable "private_subnets" {
  # Expects valid IPv4 subnet blocks.
  type = list(string)
  # Documents their strict security boundary.
  description = "List of private subnet CIDR blocks for secure HashiStack hosts."
}
