# =============================================================================
# Regional edge
# =============================================================================
# See variables.tf for why this is a module. TLS terminates at the application
# load balancer. The WAF is regional and associated to that load balancer.
# Managed groups use override_action none, which means the group's own block
# action is kept. count is not used to "monitor first"; a new deployment
# that only counts attacks is not a control.
#
# The log group name must start with aws-waf-logs-. AWS rejects any other
# prefix, and the error does not mention the prefix.

terraform {
  required_version = ">= 1.17.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  waf_managed_rules = {
    AWSManagedRulesAmazonIpReputationList = 10
    AWSManagedRulesCommonRuleSet          = 20
    AWSManagedRulesKnownBadInputsRuleSet  = 30
    AWSManagedRulesSQLiRuleSet            = 40
    AWSManagedRulesLinuxRuleSet           = 50
  }
}

resource "aws_lb_target_group" "app" {
  name                 = "${var.name_prefix}-${var.name}-app"
  port                 = 8080
  protocol             = "HTTP"
  vpc_id               = var.vpc_id
  target_type          = "instance"
  deregistration_delay = 30

  health_check {
    enabled             = true
    protocol            = "HTTP"
    port                = "8082"
    path                = "/ping"
    matcher             = "200"
    healthy_threshold   = 2
    unhealthy_threshold = 2
    interval            = 10
  }
}

resource "aws_lb_target_group" "boundary_worker" {
  name                 = "${var.name_prefix}-${var.name}-bworker"
  port                 = 9202
  protocol             = "TCP"
  vpc_id               = var.vpc_id
  target_type          = "instance"
  deregistration_delay = 30

  health_check {
    protocol            = "TCP"
    port                = "9202"
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group" "boundary_api" {
  count = var.controllers ? 1 : 0

  name                 = "${var.name_prefix}-${var.name}-bapi"
  port                 = 9200
  protocol             = "TCP"
  vpc_id               = var.vpc_id
  target_type          = "instance"
  deregistration_delay = 30

  health_check {
    protocol            = "TCP"
    port                = "9200"
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group" "boundary_cluster" {
  count = var.controllers ? 1 : 0

  name                 = "${var.name_prefix}-${var.name}-bcluster"
  port                 = 9201
  protocol             = "TCP"
  vpc_id               = var.vpc_id
  target_type          = "instance"
  deregistration_delay = 30

  health_check {
    protocol            = "TCP"
    port                = "9201"
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb" "app" {
  name                       = "${var.name_prefix}-${var.name}-app"
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = var.public_subnet_ids
  security_groups            = [var.alb_security_group_id]
  drop_invalid_header_fields = true
  desync_mitigation_mode     = "strictest"
  enable_deletion_protection = true
  enable_http2               = true
  idle_timeout               = 60

  access_logs {
    bucket  = var.log_bucket_id
    enabled = true
    prefix  = "app"
  }
}

resource "aws_lb_listener" "app_https" {
  load_balancer_arn = aws_lb.app.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-Res-2021-06"
  certificate_arn   = var.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

resource "aws_lb_listener" "app_http" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb" "boundary" {
  name                             = "${var.name_prefix}-${var.name}-boundary"
  load_balancer_type               = "network"
  internal                         = false
  subnets                          = var.public_subnet_ids
  security_groups                  = [var.boundary_nlb_security_group_id]
  enable_deletion_protection       = true
  enable_cross_zone_load_balancing = true

  access_logs {
    bucket  = var.log_bucket_id
    enabled = true
    prefix  = "boundary"
  }
}

resource "aws_lb_listener" "boundary_worker" {
  load_balancer_arn = aws_lb.boundary.arn
  port              = 9202
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.boundary_worker.arn
  }
}

resource "aws_lb_listener" "boundary_api" {
  count = var.controllers ? 1 : 0

  load_balancer_arn = aws_lb.boundary.arn
  port              = 9200
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.boundary_api[0].arn
  }
}

resource "aws_lb" "boundary_cluster" {
  count = var.controllers ? 1 : 0

  name                             = "${var.name_prefix}-${var.name}-bcluster"
  load_balancer_type               = "network"
  internal                         = true
  subnets                          = var.private_subnet_ids
  security_groups                  = var.controllers ? [var.boundary_cluster_security_group_id] : []
  enable_deletion_protection       = true
  enable_cross_zone_load_balancing = true
}

resource "aws_lb_listener" "boundary_cluster" {
  count = var.controllers ? 1 : 0

  load_balancer_arn = aws_lb.boundary_cluster[0].arn
  port              = 9201
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.boundary_cluster[0].arn
  }
}

resource "aws_wafv2_web_acl" "app" {
  name  = "${var.name_prefix}-${var.name}-app"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  rule {
    name     = "rate"
    priority = 1

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = 2000
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.name_prefix}-${var.name}-rate"
      sampled_requests_enabled   = true
    }
  }

  dynamic "rule" {
    for_each = local.waf_managed_rules
    content {
      name     = rule.key
      priority = rule.value

      override_action {
        none {}
      }

      statement {
        managed_rule_group_statement {
          name        = rule.key
          vendor_name = "AWS"
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${var.name_prefix}-${var.name}-${rule.key}"
        sampled_requests_enabled   = true
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.name_prefix}-${var.name}-app"
    sampled_requests_enabled   = true
  }
}

resource "aws_cloudwatch_log_group" "waf" {
  # The prefix is an AWS requirement, not a naming preference.
  name              = "aws-waf-logs-${var.name_prefix}-${var.name}"
  retention_in_days = 90
  kms_key_id        = var.audit_kms_key_arn
}

resource "aws_cloudwatch_log_resource_policy" "waf" {
  policy_name = "${var.name_prefix}-waf-${var.name}"

  policy_document = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowWAFLogDelivery"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource  = "${aws_cloudwatch_log_group.waf.arn}:*"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = data.aws_caller_identity.current.account_id
        }
        ArnLike = {
          "aws:SourceArn" = "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"
        }
      }
    }]
  })
}

resource "aws_wafv2_web_acl_association" "app" {
  resource_arn = aws_lb.app.arn
  web_acl_arn  = aws_wafv2_web_acl.app.arn
}

resource "aws_wafv2_web_acl_logging_configuration" "app" {
  resource_arn            = aws_wafv2_web_acl.app.arn
  log_destination_configs = [aws_cloudwatch_log_group.waf.arn]

  depends_on = [aws_cloudwatch_log_resource_policy.waf]
}
