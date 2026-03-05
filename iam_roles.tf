# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - IAM MACHINE IDENTITIES
# ==============================================================================
# This file establishes the critical machine identity roles for the EC2 nodes.
# Specifically, nodes require the native ability to query the AWS API
# for matching EC2 instance tags during the Consul/Nomad automated raft joining.
# ==============================================================================

# ------------------------------------------------------------------------------
# EC2 Assume Role Trust Policy
# ------------------------------------------------------------------------------
# Dynamically generates the trust JSON enabling EC2 instances to assume roles natively.
data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    # Narrowly authorizes only EC2 services to assume this identity.
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

# ------------------------------------------------------------------------------
# Core Machine Identity
# ------------------------------------------------------------------------------
# Centralized IAM role utilized by both Control Plane and Data Plane nodes.
resource "aws_iam_role" "hashistack_node" {
  name = "enytc-hashistack-node-role"

  # Auditable description mapping the IAM identity to the physical infrastructure.
  description = "Grants automated discovery rights to HashiStack EC2s for cluster forming."

  # Attaches the EC2 trusted policy defined above.
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json

  tags = { Name = "enytc-hashistack-node-role" }
}

# ------------------------------------------------------------------------------
# Describe Instances Access Policy
# ------------------------------------------------------------------------------
# The specific permissions letting a node discover its peers through tags natively.
resource "aws_iam_role_policy" "consul_auto_join" {
  name = "enytc-consul-auto-join-policy"
  role = aws_iam_role.hashistack_node.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Grants the smallest possible privilege required to parse the tag values.
        Action = ["ec2:DescribeInstances"]
        Effect = "Allow"
        # Since this API call requires surveying all instances, resource must be *.
        Resource = "*"
      }
    ]
  })
}

# ------------------------------------------------------------------------------
# Instance Profile Attachment
# ------------------------------------------------------------------------------
# The bridging abstraction allowing Terraform ASGs to attach the role hardware-side directly.
resource "aws_iam_instance_profile" "hashistack_node" {
  # Formal mapping identifying the profile explicitly.
  name = "enytc-hashistack-node-profile"

  # Links the profile statically to the identity created.
  role = aws_iam_role.hashistack_node.name
}
