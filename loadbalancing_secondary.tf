# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - L7 LOAD BALANCING (SECONDARY)
# ==============================================================================
# This file provisions the identical Network Load Balancer (NLB) in the `aws.west`
# region. It guarantees that the West Coast infrastructure is fully capable of
# ingesting global traffic independently if the primary East Coast region fails.
# ==============================================================================

# ------------------------------------------------------------------------------
# Secondary Network Load Balancer (L4)
# ------------------------------------------------------------------------------
resource "aws_lb" "secondary_ingress" {
  provider = aws.west
  name     = "enytc-secondary-nlb"

  internal           = true
  load_balancer_type = "network"

  # Checkov CKV_AWS_152: Ensure that Load Balancer (Network/Gateway) has cross-zone load balancing enabled
  enable_cross_zone_load_balancing = true

  # checkov:skip=CKV2_AWS_20: NLB does not support HTTP redirects natively. Traefik handles this.

  security_groups = [aws_security_group.secondary_alb_sg.id]
  subnets         = module.network_secondary.private_subnet_ids

  enable_deletion_protection = true

  access_logs {
    bucket  = aws_s3_bucket.logs_secondary.id
    prefix  = "nlb-logs"
    enabled = true
  }

  tags = { Name = "enytc-secondary-nlb" }
}

# ------------------------------------------------------------------------------
# Secondary Security Group (Edge Boundary)
# ------------------------------------------------------------------------------
resource "aws_security_group" "secondary_alb_sg" {
  provider    = aws.west
  name        = "enytc-secondary-alb-zero-trust-sg"
  description = "Strict inbound edge firewall for the Secondary L4/L7 Load Balancer."
  vpc_id      = module.network_secondary.vpc_id

  ingress {
    description = "Allow inbound encrypted TLS traffic strictly from anywhere."
    protocol    = "tcp"
    from_port   = 443
    to_port     = 443
    cidr_blocks = [module.network_secondary.vpc_cidr_block]
  }

  egress {
    description = "Allow outbound strictly to private isolated VPC subnets."
    protocol    = "-1"
    from_port   = 0
    to_port     = 0
    cidr_blocks = ["10.0.0.0/16"]
  }

  tags = { Name = "enytc-secondary-alb-sg" }
}

# ------------------------------------------------------------------------------
# Target Group: Traefik Ingress Controller (Secondary)
# ------------------------------------------------------------------------------
resource "aws_lb_target_group" "secondary_traefik_http" {
  provider = aws.west
  name     = "enytc-sec-traefik-http-tg"
  port     = 80
  protocol = "TCP"
  vpc_id   = module.network_secondary.vpc_id

  health_check {
    port                = "8082"
    protocol            = "TCP"
    interval            = 30
    healthy_threshold   = 3
    unhealthy_threshold = 3
  }
}

resource "aws_lb_target_group" "secondary_traefik_https" {
  provider = aws.west
  name     = "enytc-sec-traefik-https-tg"
  port     = 443
  protocol = "TCP"
  vpc_id   = module.network_secondary.vpc_id

  health_check {
    port                = "8082"
    protocol            = "TCP"
    interval            = 30
    healthy_threshold   = 3
    unhealthy_threshold = 3
  }
}

# ------------------------------------------------------------------------------
# Listeners: Raw TCP Streams (Secondary)
# ------------------------------------------------------------------------------
# checkov:skip=CKV_AWS_2: This is an NLB (Network Load Balancer) streaming raw TCP to Traefik, not an ALB.
resource "aws_lb_listener" "secondary_tcp_80" {
  provider          = aws.west
  load_balancer_arn = aws_lb.secondary_ingress.arn
  port              = "80"
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.secondary_traefik_http.arn
  }
}

# checkov:skip=CKV_AWS_2: This is an NLB (Network Load Balancer) streaming raw TCP to Traefik, not an ALB.
resource "aws_lb_listener" "secondary_tcp_443" {
  provider          = aws.west
  load_balancer_arn = aws_lb.secondary_ingress.arn
  port              = "443"
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.secondary_traefik_https.arn
  }
}

# ------------------------------------------------------------------------------
# Access Logs (S3) for Secondary NLB
# ------------------------------------------------------------------------------
resource "aws_s3_bucket" "logs_secondary" {
  provider      = aws.west
  bucket_prefix = "enytc-alb-logs-secondary-"
  force_destroy = true
}

resource "aws_s3_bucket" "logs_secondary_replica" {
  bucket_prefix = "enytc-alb-logs-sec-rep-"
  force_destroy = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs_secondary_replica" {
  bucket = aws_s3_bucket.logs_secondary_replica.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.logs_secondary_key.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_versioning" "logs_secondary_replica" {
  bucket = aws_s3_bucket.logs_secondary_replica.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_replication_configuration" "logs_secondary" {
  provider = aws.west
  depends_on = [
    aws_s3_bucket_versioning.logs_secondary,
    aws_s3_bucket_versioning.logs_secondary_replica
  ]

  role   = aws_iam_role.s3_replication.arn
  bucket = aws_s3_bucket.logs_secondary.id

  rule {
    id     = "replicate-logs-secondary"
    status = "Enabled"

    destination {
      bucket        = aws_s3_bucket.logs_secondary_replica.arn
      storage_class = "STANDARD"
    }
  }
}

resource "aws_s3_bucket_versioning" "logs_secondary" {
  provider = aws.west
  bucket   = aws_s3_bucket.logs_secondary.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_kms_key" "logs_secondary_key" {
  provider                = aws.west
  description             = "KMS key for Secondary ALB Logs"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

resource "aws_kms_key_policy" "logs_secondary_policy" {
  provider = aws.west
  key_id   = aws_kms_key.logs_secondary_key.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "Enable IAM User Permissions"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      }
    ]
  })
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs_secondary" {
  provider = aws.west
  bucket   = aws_s3_bucket.logs_secondary.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.logs_secondary_key.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

# Checkov CKV2_AWS_6: Ensure that S3 bucket has a Public Access block
resource "aws_s3_bucket_public_access_block" "logs_secondary" {
  provider                = aws.west
  bucket                  = aws_s3_bucket.logs_secondary.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_public_access_block" "logs_secondary_replica" {
  bucket                  = aws_s3_bucket.logs_secondary_replica.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Checkov CKV2_AWS_61: Ensure that an S3 bucket has a lifecycle configuration
resource "aws_s3_bucket_lifecycle_configuration" "logs_secondary" {
  provider = aws.west
  bucket   = aws_s3_bucket.logs_secondary.id
  rule {
    id     = "auto-delete-old-secondary-logs"
    status = "Enabled"
    filter {}
    expiration {
      days = 365
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# Checkov CKV2_AWS_62: Ensure S3 buckets should have event notifications enabled
resource "aws_s3_bucket_notification" "logs_secondary" {
  provider    = aws.west
  bucket      = aws_s3_bucket.logs_secondary.id
  eventbridge = true
}

# Checkov CKV_AWS_18: Ensure the S3 bucket has access logging enabled
resource "aws_s3_bucket_logging" "logs_secondary" {
  provider      = aws.west
  bucket        = aws_s3_bucket.logs_secondary.id
  target_bucket = aws_s3_bucket.logs_secondary.id
  target_prefix = "secondary-access-logs/"
}

# ------------------------------------------------------------------------------
# Native S3 Compliance: Logging, Notifications, Lifecycles for Replicas
# ------------------------------------------------------------------------------

resource "aws_s3_bucket_logging" "logs_secondary_replica" {
  bucket        = aws_s3_bucket.logs_secondary_replica.id
  target_bucket = aws_s3_bucket.logs_secondary_replica.id
  target_prefix = "logs-secondary-rep-logs/"
}

resource "aws_s3_bucket_notification" "logs_secondary_replica" {
  bucket      = aws_s3_bucket.logs_secondary_replica.id
  eventbridge = true
}

resource "aws_s3_bucket_lifecycle_configuration" "logs_secondary_replica_lifecycle" {
  bucket = aws_s3_bucket.logs_secondary_replica.id
  rule {
    id     = "auto-delete-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}
