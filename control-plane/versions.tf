# =============================================================================
# Control plane state
# =============================================================================
# Separate from the VPC on purpose. Vault, Boundary, and Consul intentions
# cannot be applied until the cluster is up and Vault has been initialized by
# an operator. Putting them in the network state means a bad policy apply can
# plan a VPC replacement, and it means the network cannot be applied until
# Vault exists, which is the cycle the previous repository had.
#
# Apply is manual. CI validates this directory and does not apply it.
# The backend key is different from the platform state. Do not point both
# at the same key.

terraform {
  required_version = "~> 1.17.3"

  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = "~> 4.0"
    }
    boundary = {
      source  = "hashicorp/boundary"
      version = "~> 1.1"
    }
    consul = {
      source  = "hashicorp/consul"
      version = "~> 2.20"
    }
  }

  backend "s3" {
    key          = "izanami/control-plane/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
