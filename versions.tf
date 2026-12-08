# =============================================================================
# Terraform and provider constraints
# =============================================================================
# Pin the 1.17 minor release. Terraform minors are where behavior changes,
# including state and plan semantics. Patches inside 1.17 are allowed.
# Do not widen this to ">= 1.5" again: that range accepted versions that
# predate S3 native locking (use_lockfile), which this backend uses instead
# of a DynamoDB lock table.
#
# The backend block is partial on purpose. Bucket, Region, and KMS key are
# supplied at init from backend.hcl (see backend.hcl.sample) or -backend-config.
# Those values do not belong in git: they identify the account. State contains
# resource ids and, for the control-plane stack, Vault material. The bucket
# must be created by hand once, with versioning, public access blocked, and
# a customer-managed key, before the first init. Terraform cannot create the
# bucket it stores its own state in.
#
# use_lockfile stores the lock next to the state object. It needs Terraform
# 1.10 or newer. Do not add a DynamoDB lock table beside it; two lock systems
# will disagree.

terraform {
  required_version = "~> 1.17.3"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  backend "s3" {
    key          = "izanami/platform/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
