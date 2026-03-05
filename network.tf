# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - ROOT NETWORKING TOPOLOGY
# ==============================================================================
# This file instantiates the multi-region secure network module logic.
# It defines an aggressively segmented public/private VPC topology utilizing
# the 'us-east-1' provider (and eventually 'us-west-2' for HA clustering),
# strictly honoring the Zero Trust network boundary architecture protocols.
# ==============================================================================

# ------------------------------------------------------------------------------
# Primary Region (US East 1) Secure Network
# ------------------------------------------------------------------------------
# Invoking the heavily audited and encapsulated infrastructure network module
# to standardize deployment models strictly without configuration drift.
module "network_primary" {
  # Directs Terraform to source the module logic exactly from our local directory.
  source = "./modules/network"

  # Applies the foundational labeling string for resources placed inside.
  environment = "production-primary"

  # We establish an expansive /16 block ensuring dense computational horizontal scale.
  vpc_cidr = "10.0.0.0/16"

  # We strategically pick two of the highest capacity US East zones to prevent outage risks.
  azs = ["us-east-1a", "us-east-1b"]

  # We define narrow /24 ingress segments for public gateways, prioritizing tight scopes.
  public_subnets = ["10.0.1.0/24", "10.0.2.0/24"]

  # We allocate substantially larger /20 segment ranges explicitly for hyper-scaled Nomad clients.
  # This provides thousands of internal IP allocations strictly walled off from the Internet.
  private_subnets = ["10.0.16.0/20", "10.0.32.0/20"]
}

# ------------------------------------------------------------------------------
# Secondary Region (US West 2) Secure Network
# ------------------------------------------------------------------------------
# Standing up secondary cluster architecture for cross-continental HashiStack resilience.
module "network_secondary" {
  # Repeating the local source call enforces 1:1 behavioral synchronization with primary.
  source = "./modules/network"

  # To define regional boundary logic, this explicitly forces the secondary terraform provider block.
  providers = {
    # This maps the root 'aws.west' configuration rigidly into the module's execution context.
    aws = aws.west
  }

  # Delineates this environment strictly visually when debugging across multi-org consoles.
  environment = "production-secondary"

  # We use a non-overlapping /16 block exclusively to allow future peering Transit Gateways cleanly.
  vpc_cidr = "10.1.0.0/16"

  # We isolate our secondary clusters explicitly across dependable West coast AZ fault domains.
  azs = ["us-west-2a", "us-west-2b"]

  # Mirroring the subnet scaling footprint established natively in the primary region exactly.
  public_subnets = ["10.1.1.0/24", "10.1.2.0/24"]

  # Private node IP spacing remains equally expansive, allowing horizontal scaling replication parity.
  private_subnets = ["10.1.16.0/20", "10.1.32.0/20"]
}
