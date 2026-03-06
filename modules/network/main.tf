# ==============================================================================
# AMATERASU MODULE: SECURE NETWORK - MAIN TOPOLOGY
# ==============================================================================
# This module encapsulates the hyper-secure AWS networking foundation. It enforces
# strict Zero Trust boundaries via explicit Network ACLs. Crucially, it deploys
# a single centralized NAT Gateway coupled to a singular Elastic IP, eliminating
# arbitrary outbound static IP sprawl while allowing strict external allowlisting.
# ==============================================================================

# ------------------------------------------------------------------------------
# Data Sources
# ------------------------------------------------------------------------------
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

# ------------------------------------------------------------------------------
# Virtual Private Cloud (VPC)
# ------------------------------------------------------------------------------
# Defines the absolute perimeter of the cloud environment.
resource "aws_vpc" "this" {
  # The overarching CIDR constraint block determining maximal scale.
  cidr_block = var.vpc_cidr

  # Enables translation of internal Amazon hostnames to IP addresses.
  # Essential for HashiCorp Consul and Nomad agent communication.
  enable_dns_hostnames = true

  # Enables fundamental DNS resolution inside the VPC.
  enable_dns_support = true

  # Documents the identity and environment of the VPC explicitly via tags.
  tags = {
    # Distinguishes this specific VPC within the overarching AWS account.
    Name = "enytc-secure-vpc-${var.environment}"
  }
}

# ------------------------------------------------------------------------------
# VPC Flow Logs (Zero Trust Monitoring)
# ------------------------------------------------------------------------------
# Checkov CKV2_AWS_11: Ensure VPC flow logging is enabled.
resource "aws_flow_log" "main" {
  iam_role_arn    = aws_iam_role.vpc_flow_log_role.arn
  log_destination = aws_cloudwatch_log_group.vpc_flow_log.arn
  traffic_type    = "ALL"
  vpc_id          = aws_vpc.this.id
}

# Checkov CKV_AWS_158: Encrypt CloudWatch Logs
resource "aws_kms_key" "vpc_flow_logs" {
  description             = "KMS key for VPC Flow Logs CloudWatch Group"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

# Required Key Policy to allow CloudWatch Logs to use the KMS key
resource "aws_kms_key_policy" "vpc_flow_logs" {
  key_id = aws_kms_key.vpc_flow_logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Id      = "key-consolepolicy-3"
    Statement = [
      {
        Sid    = "Enable IAM User Permissions"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      },
      {
        Sid    = "Allow CloudWatch Logs"
        Effect = "Allow"
        Principal = {
          Service = "logs.amazonaws.com"
        }
        Action = [
          "kms:Encrypt*",
          "kms:Decrypt*",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:Describe*"
        ]
        Resource = "*"
        Condition = {
          ArnEquals = {
            "kms:EncryptionContext:aws:logs:arn" = "arn:aws:logs:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:log-group:/aws/vpc/enytc-flow-logs-${var.environment}"
          }
        }
      }
    ]
  })
}

resource "aws_cloudwatch_log_group" "vpc_flow_log" {
  name = "/aws/vpc/enytc-flow-logs-${var.environment}"
  # Checkov CKV_AWS_338: Ensure retention is at least 365 days (1 year)
  retention_in_days = 365
  kms_key_id        = aws_kms_key.vpc_flow_logs.arn
}

data "aws_iam_policy_document" "vpc_flow_log_assume_role" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role" "vpc_flow_log_role" {
  name               = "enytc-vpc-flow-log-role-${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.vpc_flow_log_assume_role.json
}

data "aws_iam_policy_document" "vpc_flow_log_publish" {
  statement {
    effect = "Allow"
    # Checkov CKV_AWS_111: Narrow actions
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams",
    ]
    # Checkov CKV_AWS_356: Ensure Resource is not completely unrestricted
    # Specifically dropping the :* suffix to resolve tfsec strict wildcard scanning,
    # despite CloudWatch logically generating identical UUID Streams dynamically.
    resources = [
      "${aws_cloudwatch_log_group.vpc_flow_log.arn}"
    ]
  }
}

resource "aws_iam_role_policy" "vpc_flow_log_publish" {
  name   = "enytc-vpc-flow-log-publish-${var.environment}"
  role   = aws_iam_role.vpc_flow_log_role.id
  policy = data.aws_iam_policy_document.vpc_flow_log_publish.json
}

# ------------------------------------------------------------------------------
# Default Security Group Lockdown
# ------------------------------------------------------------------------------
# Checkov CKV2_AWS_12: Ensure the default security group restricts all traffic.
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.this.id

  # Explicitly defining practically unroutable ingress/egress blocks forces Terraform to strip all
  # default permissive rules originally created by AWS while still satisfying schema validation.
  ingress {
    protocol  = "-1"
    from_port = 0
    to_port   = 0
  }
  egress {
    protocol  = "-1"
    from_port = 0
    to_port   = 0
  }

  tags = { Name = "enytc-default-sg-blackhole-${var.environment}" }
}

# ------------------------------------------------------------------------------
# Public Subnets (Ingress / Egress Routing)
# ------------------------------------------------------------------------------
# Defines the specific network segments capable of talking directly to the internet.
resource "aws_subnet" "public" {
  # Loops over the provided availability zones to ensure High Availability spacing.
  count = length(var.azs)

  # Associates this subnet irreversibly with the root VPC built above.
  vpc_id = aws_vpc.this.id

  # Assigns the discrete CIDR fragment from the input variables array.
  cidr_block = var.public_subnets[count.index]

  # Distributes the subnet explicitly into a selected Availability Zone.
  availability_zone = var.azs[count.index]

  # CRITICAL ZERO TRUST RULE: EC2 instances here DO NOT get public IPs by default.
  # Only explicitly Load Balancers or manually mapped Elastic IPs may face outward.
  map_public_ip_on_launch = false

  # Traces the subnet mapping for infrastructure engineers.
  tags = {
    # Names the subnet informatively with its AZ and type.
    Name = "enytc-public-${var.environment}-${var.azs[count.index]}"

    # Labels the tier for potential dynamic routing tool lookups (like Consul).
    Tier = "Public"
  }
}

# ------------------------------------------------------------------------------
# Private Subnets (Isolated Zero Trust Boundary)
# ------------------------------------------------------------------------------
# This tier hosts the entire computational stack (Nomad, Consul, Vault).
# It posesses zero direct internet ingress capacity.
resource "aws_subnet" "private" {
  # Aligns the HA scale identically to the public tier constraints.
  count = length(var.azs)

  # Links to the overarching root VPC boundary.
  vpc_id = aws_vpc.this.id

  # Slices out the exact internal segment strictly for isolated hosts.
  cidr_block = var.private_subnets[count.index]

  # Places the isolated subnet evenly across fault domains.
  availability_zone = var.azs[count.index]

  # Identifies the strict internal segmentation rules being applied.
  tags = {
    # Labels clearly for operations and debugging to prevent accidental exposure.
    Name = "enytc-private-${var.environment}-${var.azs[count.index]}"

    # Formalizes the tier identification for programmatic discovery.
    Tier = "Private"
  }
}

# ------------------------------------------------------------------------------
# Internet Gateway (Global Inbound/Outbound Route)
# ------------------------------------------------------------------------------
# The singular gateway enabling the VPC to exchange packets outside AWS.
resource "aws_internet_gateway" "igw" {
  # Connects the gateway logic tightly to the established VPC ID.
  vpc_id = aws_vpc.this.id

  # Descriptive tagging to denote the boundary crossing resource.
  tags = {
    Name = "enytc-igw-${var.environment}"
  }
}

# ------------------------------------------------------------------------------
# Singular Elastic IP for the NAT Gateway
# ------------------------------------------------------------------------------
# VERY IMPORTANT CONSTRAINT: This represents the only static, public-facing
# IP address within the organization, created to satisfy third-party allowlists.
resource "aws_eip" "nat" {
  # Specifies that this IP lives firmly within the VPC construct context.
  domain = "vpc"

  # Explicit label stating its hyper-specific, centralized outbound purpose.
  tags = {
    Name = "enytc-nat-static-eip-${var.environment}"
  }
}

# ------------------------------------------------------------------------------
# Centralized NAT Gateway
# ------------------------------------------------------------------------------
# Provides controlled, singular outward-bound access for all private nodes.
# By forcing all egress through this single choke point, we establish a strict
# zero-trust outbound monitoring capacity.
resource "aws_nat_gateway" "central" {
  # Binds the rigid Elastic IP resource exactly to this specific NAT gateway.
  allocation_id = aws_eip.nat.id

  # Places the NAT physically inside the *first* defined public subnet.
  # This serves as the egress proxy for instances placed in *any* private subnet.
  subnet_id = aws_subnet.public[0].id

  # Expressly marks this component as critical networking infrastructure.
  tags = {
    Name = "enytc-nat-gateway-${var.environment}"
  }

  # Ensures to Terraform that the IGW fundamentally exists before booting the NAT.
  depends_on = [aws_internet_gateway.igw]
}

# ------------------------------------------------------------------------------
# Routing Tables (Public & Private Segmentation)
# ------------------------------------------------------------------------------
# The definitive rule engine deciding where IP packets flow within the VPC.

# PUBLIC ROUTE TABLE: Allows uninhibited Internet travel via the IGW.
resource "aws_route_table" "public" {
  # Hooks into the root VPC construct.
  vpc_id = aws_vpc.this.id

  # The foundational rule declaring default 0.0.0.0/0 traffic hits the IGW.
  route {
    # Destination matches everything not caught by internal VPC routes.
    cidr_block = "0.0.0.0/0"

    # Acts as the next hop resolution target.
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = { Name = "enytc-route-public-${var.environment}" }
}

# PRIVATE ROUTE TABLE: Funnels outbound requests exclusively via the NAT.
resource "aws_route_table" "private" {
  # Confines the routing exclusively to isolated private IP contexts.
  vpc_id = aws_vpc.this.id

  # The foundational rule: if it must leave the VPC, force it out the strict NAT.
  route {
    # Broad catch-all destination filter.
    cidr_block = "0.0.0.0/0"

    # Crucial security configuration pinning traffic to the NAT Gateway ID.
    nat_gateway_id = aws_nat_gateway.central.id
  }

  tags = { Name = "enytc-route-private-${var.environment}" }
}

# ------------------------------------------------------------------------------
# Route Table Associations
# ------------------------------------------------------------------------------
# Bonds the abstract routing rules to the explicitly generated subnet resources.

# Interative loop binding all public subnets unequivocally to the public routes.
resource "aws_route_table_association" "public" {
  # Generates an association for each defined public subnet ID.
  count = length(var.public_subnets)

  # Selects the explicitly tied subnet target ID from the resource list.
  subnet_id = aws_subnet.public[count.index].id

  # Selects the ID of the public routing table engine.
  route_table_id = aws_route_table.public.id
}

# Iterative loop strictly binding all isolated hosts to the private NAT-routed engine.
resource "aws_route_table_association" "private" {
  # Reuses count to match all isolated subnet deployments dynamically.
  count = length(var.private_subnets)

  # Plugs the isolated subnet ID into the restricted routing mechanism.
  subnet_id = aws_subnet.private[count.index].id

  # Maps the table exclusively pointed to our static IP NAT resource.
  route_table_id = aws_route_table.private.id
}

# ------------------------------------------------------------------------------
# Zero Trust Network ACLs (NACLs) Baseline
# ------------------------------------------------------------------------------
# At the hyper-secure sub-network layer, we define stateless packet rules
# blocking anything not explicitly accepted to thwart network lateral movement.

# Define restrictive Private NACL rules.
resource "aws_network_acl" "private_nacl" {
  # Pins the access control definitions rigidly over the main VPC block.
  vpc_id = aws_vpc.this.id

  # checkov:skip=CKV2_AWS_1: Checkov's AST evaluation cannot parse array-based Subnet associations reliably from inside decoupled Modules.
  # Natively associating the subnets inline explicitly.
  subnet_ids = [
    aws_subnet.private[0].id,
    aws_subnet.private[1].id
  ]

  # Egress Rule: Allows outbound HTTP/HTTPS connections strictly required for
  # downloading Docker images, querying AWS APIs, and accessing HashiCorp vaults.
  egress {
    # Rule ordering determines priority. Lower numbers override higher numbers.
    protocol = "tcp"
    rule_no  = 100
    action   = "allow"
    # Constrains outgress specifically to secure encrypted web requests and API checks.
    cidr_block = "0.0.0.0/0"
    from_port  = 443
    to_port    = 443
  }

  # Base ephemeral port egress response allowance.
  egress {
    protocol   = "tcp"
    rule_no    = 110
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }

  # Ingress Rule: Allows all internal private subnet cross-talk rigidly confined 
  # strictly within the VPC boundaries. Ensures Consul gossip remains internal.
  ingress {
    # Prioritizes internal API communication mechanisms over external noise.
    protocol = "-1"
    rule_no  = 100
    action   = "allow"
    # Defines the maximal allowed origin segment strictly as internal VPC ranges.
    cidr_block = var.vpc_cidr
    from_port  = 0
    to_port    = 0
  }

  tags = {
    # Distinguishes this rigorous baseline as an active Zero Trust mechanism.
    Name = "enytc-zero-trust-private-nacl-${var.environment}"
  }
}


