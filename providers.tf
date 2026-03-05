# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - TERRAFORM PROVIDERS
# ==============================================================================
# This file configures the primary cloud providers used for the production
# environment. It establishes the multi-region AWS setup (us-east-1 as primary,
# us-west-2 as secondary) and ensures all created resources are tagged.
# ==============================================================================

# ------------------------------------------------------------------------------
# Terraform Constraints
# ------------------------------------------------------------------------------
# Defines the required terraform binary version and provider dependencies.
terraform {
  # We enforce a recent Terraform version to support standard AWS features safely.
  required_version = ">= 1.5.0"

  # We declare the AWS provider explicitly to lock the source and version.
  required_providers {
    # The aws provider is necessary to build out the secure, scalable infrastructure.
    aws = {
      # Utilizing the official hashicorp AWS provider.
      source = "hashicorp/aws"
      # Version locking guarantees that API changes do not unexpectedly break our infra.
      version = "~> 5.0"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "~> 3.24"
    }
    nomad = {
      source  = "hashicorp/nomad"
      version = "~> 2.1"
    }
    consul = {
      source  = "hashicorp/consul"
      version = "~> 2.20"
    }
  }
}

# ------------------------------------------------------------------------------
# Primary Region Provider (US East 1)
# ------------------------------------------------------------------------------
# This provider block configures the primary AWS region.
# It acts as the default provider for all resources not explicitly using an alias.
provider "aws" {
  # The primary region selected for deployment due to extensive feature availability.
  region = "us-east-1"

  # Applies global tags across every single resource created by this provider.
  # This addresses the user requirement to tag everything automatically.
  default_tags {
    tags = {
      # Mandates that all resources are identifiable as Terraform-managed.
      CreatedBy = "Terraform"
      # Tracks the environment context.
      Environment = "Production"
    }
  }
}

# ------------------------------------------------------------------------------
# Secondary Region Provider (US West 2)
# ------------------------------------------------------------------------------
# This configures the secondary AWS region for geographic failover and HA.
# It must be explicitly referenced using the `provider = aws.west` attribute.
provider "aws" {
  # The alias enables us to selectively route resource creation to this provider.
  alias = "west"

  # The secondary region chosen for geographical dispersion and fault tolerance.
  region = "us-west-2"

  # Applies the same global tagging requirements to the secondary region.
  default_tags {
    tags = {
      # Ensures consistency in resource tracking across all regions.
      CreatedBy = "Terraform"
      # Tracks the environment context just like the primary provider.
      Environment = "Production"
    }
  }
}
