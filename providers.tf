# =============================================================================
# AWS providers
# =============================================================================
# us-east-1 is the default provider and the writer Region for Aurora and
# Boundary. us-west-2 is aws.west. Every regional resource in the west must
# set provider = aws.west or it is silently created in the east. Modules
# receive the provider with a providers map; setting it on one resource
# inside a module does not switch the module.
#
# Default tags are applied by the provider, not copied onto every resource.
# A resource-level tag with the same key overrides the default. Do not put
# secrets or account identifiers in tags. Tags are visible in billing, the
# console, and instance metadata.

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Application        = var.name_prefix
      Environment        = "production"
      Owner              = var.owner
      ManagedBy          = "terraform"
      DataClassification = "confidential"
      ComplianceScope    = "soc2-hipaa-pci-dss"
    }
  }
}

provider "aws" {
  alias  = "west"
  region = "us-west-2"

  default_tags {
    tags = {
      Application        = var.name_prefix
      Environment        = "production"
      Owner              = var.owner
      ManagedBy          = "terraform"
      DataClassification = "confidential"
      ComplianceScope    = "soc2-hipaa-pci-dss"
    }
  }
}

data "aws_caller_identity" "current" {}

data "aws_region" "primary" {}

data "aws_region" "secondary" {
  provider = aws.west
}
