# =============================================================================
# One Region of the network
# =============================================================================
# What this replaces, and why the old shape could not boot:
#
# - One NAT gateway for every private subnet. A single NAT dies with its
#   Availability Zone and takes outbound traffic, package pulls, and
#   cross-Region API calls with it. The EIPs are outputs so a partner
#   allow-list can include all three. One EIP is not highly available.
# - Private NACL ingress allows ephemeral ports from anywhere. NACLs are
#   stateless. An outbound connection to port 443 comes back to an ephemeral
#   port. The previous NACL allowed that outbound call and then dropped the
#   reply, so nodes could not reach AWS, DNS answers from outside, or image
#   registries. Security groups, which are stateful, are where least privilege
#   belongs. The NACL's job is to reject unsolicited inbound connections.
# - Interface endpoints keep KMS, Secrets Manager, EC2, SSM, STS, logs, and
#   ECR on the Amazon network. The S3 gateway endpoint is free and is what
#   image layers and Raft snapshots should use. NAT remains for destinations
#   that have no endpoint (payment processors, the other Region's EC2 API).
# - Flow logs go to CloudWatch for 90 days (investigation) and to S3 for
#   seven years (retention). The IAM policy includes the log stream ARN.
#   Granting only the log group ARN fails PutLogEvents; that was a real bug
#   introduced to satisfy a scanner.
#
# Instances never get a public IP. map_public_ip_on_launch is false, and the
# default security group has no rules. The default NACL is left with no
# subnets and no allows, so a subnet that forgets its association is closed.

terraform {
  required_version = ">= 1.17.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  region     = data.aws_region.current.region
  account_id = data.aws_caller_identity.current.account_id

  public_by_az  = { for idx, az in var.azs : az => var.public_subnets[idx] }
  private_by_az = { for idx, az in var.azs : az => var.private_subnets[idx] }

  interface_endpoints = toset([
    "kms",
    "secretsmanager",
    "ec2",
    "logs",
    "monitoring",
    "ssm",
    "ssmmessages",
    "ec2messages",
    "sts",
    "ecr.api",
    "ecr.dkr",
  ])
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "${var.name_prefix}-${var.name}"
  }
}

resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id

  # No ingress and no egress. The AWS default allows all traffic from itself.
  tags = {
    Name = "${var.name_prefix}-${var.name}-default-closed"
  }
}

resource "aws_default_network_acl" "this" {
  default_network_acl_id = aws_vpc.this.default_network_acl_id
  subnet_ids             = []

  tags = {
    Name = "${var.name_prefix}-${var.name}-default-closed"
  }
}

resource "aws_default_route_table" "this" {
  default_route_table_id = aws_vpc.this.default_route_table_id

  tags = {
    Name = "${var.name_prefix}-${var.name}-default-closed"
  }
}

resource "aws_subnet" "public" {
  for_each = local.public_by_az

  vpc_id                  = aws_vpc.this.id
  cidr_block              = each.value
  availability_zone       = each.key
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.name_prefix}-${var.name}-public-${each.key}"
    Tier = "public"
  }
}

resource "aws_subnet" "private" {
  for_each = local.private_by_az

  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value
  availability_zone = each.key

  tags = {
    Name = "${var.name_prefix}-${var.name}-private-${each.key}"
    Tier = "private"
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.name_prefix}-${var.name}-igw"
  }
}

resource "aws_eip" "nat" {
  for_each = aws_subnet.public

  domain = "vpc"

  tags = {
    Name = "${var.name_prefix}-${var.name}-nat-${each.key}"
  }

  depends_on = [aws_internet_gateway.this]
}

resource "aws_nat_gateway" "this" {
  for_each = aws_subnet.public

  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = each.value.id

  tags = {
    Name = "${var.name_prefix}-${var.name}-nat-${each.key}"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = {
    Name = "${var.name_prefix}-${var.name}-public"
  }
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# One private route table per AZ, pointed at the NAT in the same AZ.
# A shared private route table would send every zone through one NAT and
# undo the point of building three of them.
resource "aws_route_table" "private" {
  for_each = aws_subnet.private

  vpc_id = aws_vpc.this.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.this[each.key].id
  }

  tags = {
    Name = "${var.name_prefix}-${var.name}-private-${each.key}"
  }
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private[each.key].id
}

resource "aws_network_acl" "public" {
  vpc_id     = aws_vpc.this.id
  subnet_ids = [for az in var.azs : aws_subnet.public[az].id]

  # ALB listeners and NAT replies. The security group, not this list, decides
  # which source addresses may open a connection.
  ingress {
    rule_no    = 100
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 443
    to_port    = 443
  }

  ingress {
    rule_no    = 110
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }

  ingress {
    rule_no    = 120
    protocol   = "-1"
    action     = "allow"
    cidr_block = var.vpc_cidr
    from_port  = 0
    to_port    = 0
  }

  egress {
    rule_no    = 100
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 443
    to_port    = 443
  }

  egress {
    rule_no    = 110
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }

  egress {
    rule_no    = 120
    protocol   = "-1"
    action     = "allow"
    cidr_block = var.vpc_cidr
    from_port  = 0
    to_port    = 0
  }

  tags = {
    Name = "${var.name_prefix}-${var.name}-public"
  }
}

resource "aws_network_acl" "private" {
  vpc_id     = aws_vpc.this.id
  subnet_ids = [for az in var.azs : aws_subnet.private[az].id]

  ingress {
    rule_no    = 100
    protocol   = "-1"
    action     = "allow"
    cidr_block = var.vpc_cidr
    from_port  = 0
    to_port    = 0
  }

  ingress {
    rule_no    = 110
    protocol   = "-1"
    action     = "allow"
    cidr_block = var.peer_cidr
    from_port  = 0
    to_port    = 0
  }

  # Return traffic for connections the instance itself opened through NAT.
  # Without this rule the NACL drops every reply from the internet.
  ingress {
    rule_no    = 120
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }

  egress {
    rule_no    = 100
    protocol   = "-1"
    action     = "allow"
    cidr_block = var.vpc_cidr
    from_port  = 0
    to_port    = 0
  }

  egress {
    rule_no    = 110
    protocol   = "-1"
    action     = "allow"
    cidr_block = var.peer_cidr
    from_port  = 0
    to_port    = 0
  }

  egress {
    rule_no    = 120
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 443
    to_port    = 443
  }

  # Amazon Time Sync is link-local, so it is not covered by the VPC CIDR rule.
  egress {
    rule_no    = 130
    protocol   = "udp"
    action     = "allow"
    cidr_block = "169.254.169.123/32"
    from_port  = 123
    to_port    = 123
  }

  tags = {
    Name = "${var.name_prefix}-${var.name}-private"
  }
}

resource "aws_security_group" "endpoints" {
  name        = "${var.name_prefix}-${var.name}-endpoints"
  description = "HTTPS from this VPC to interface VPC endpoints"
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = "${var.name_prefix}-${var.name}-endpoints"
  }
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_https" {
  security_group_id = aws_security_group.endpoints.id
  description       = "HTTPS from inside the VPC"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.vpc_cidr
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${local.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [for rt in aws_route_table.private : rt.id]

  tags = {
    Name = "${var.name_prefix}-${var.name}-s3"
  }
}

resource "aws_vpc_endpoint" "interface" {
  for_each = local.interface_endpoints

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${local.region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [for az in var.azs : aws_subnet.private[az].id]
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true

  tags = {
    Name = "${var.name_prefix}-${var.name}-${replace(each.key, ".", "-")}"
  }
}

resource "aws_cloudwatch_log_group" "flow" {
  name              = "/${var.name_prefix}/${var.name}/vpc-flow"
  retention_in_days = 90
  kms_key_id        = var.flow_log_kms_key_arn
}

data "aws_iam_policy_document" "flow_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "flow" {
  name               = "${var.name_prefix}-${var.name}-vpc-flow"
  assume_role_policy = data.aws_iam_policy_document.flow_assume.json
}

data "aws_iam_policy_document" "flow_write" {
  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]
    resources = [
      aws_cloudwatch_log_group.flow.arn,
      "${aws_cloudwatch_log_group.flow.arn}:*",
    ]
  }
}

resource "aws_iam_role_policy" "flow_write" {
  name   = "write-flow-logs"
  role   = aws_iam_role.flow.id
  policy = data.aws_iam_policy_document.flow_write.json
}

resource "aws_flow_log" "cloudwatch" {
  vpc_id                   = aws_vpc.this.id
  traffic_type             = "ALL"
  iam_role_arn             = aws_iam_role.flow.arn
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow.arn
  max_aggregation_interval = 60
}

resource "aws_flow_log" "s3" {
  vpc_id                   = aws_vpc.this.id
  traffic_type             = "ALL"
  log_destination_type     = "s3"
  log_destination          = var.flow_log_bucket_arn
  max_aggregation_interval = 60

  destination_options {
    file_format                = "parquet"
    hive_compatible_partitions = true
    per_hour_partition         = true
  }
}

resource "aws_cloudwatch_log_group" "resolver" {
  name              = "/${var.name_prefix}/${var.name}/resolver"
  retention_in_days = 90
  kms_key_id        = var.flow_log_kms_key_arn
}

resource "aws_cloudwatch_log_resource_policy" "resolver" {
  policy_name = "${var.name_prefix}-${var.name}-resolver"

  policy_document = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "route53resolver.amazonaws.com"
      }
      Action = [
        "logs:CreateLogStream",
        "logs:PutLogEvents",
      ]
      Resource = "${aws_cloudwatch_log_group.resolver.arn}:*"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
        }
        ArnLike = {
          "aws:SourceArn" = "arn:aws:route53resolver:${local.region}:${local.account_id}:resolver-query-log-config/*"
        }
      }
    }]
  })
}

resource "aws_route53_resolver_query_log_config" "this" {
  name            = "${var.name_prefix}-${var.name}"
  destination_arn = aws_cloudwatch_log_group.resolver.arn

  depends_on = [aws_cloudwatch_log_resource_policy.resolver]
}

resource "aws_route53_resolver_query_log_config_association" "this" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.this.id
  resource_id                  = aws_vpc.this.id
}
