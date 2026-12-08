# =============================================================================
# Launch template and Auto Scaling group
# =============================================================================
# IMDSv2 is required and the hop limit is 1. Containers on the node cannot
# reach the metadata service, so a compromised task cannot steal the node
# role. That is why Nomad jobs must not expect AWS credentials from the
# instance profile. Workload credentials come from Vault.
#
# Instance tags are exposed through IMDS so bootstrap can read its role
# without putting that data only in user data. The hop limit still stops
# containers from reading those tags.
#
# Health checks are EC2, not ELB. ELB health would replace every client until
# Traefik is submitted, and would replace a Raft voter because a load balancer
# does not understand quorum. The load balancer simply stops routing to a
# target that fails its own health check.
#
# A rolling refresh replaces one instance at a time and keeps at least 66
# percent in service. For three servers that is two, so quorum holds while
# one node is recycled.

terraform {
  required_version = ">= 1.17.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

resource "aws_launch_template" "this" {
  name_prefix   = "${var.name}-"
  image_id      = var.ami_id
  instance_type = var.instance_type
  ebs_optimized = true

  update_default_version = true

  iam_instance_profile {
    name = var.iam_instance_profile
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  monitoring {
    enabled = true
  }

  network_interfaces {
    device_index                = 0
    associate_public_ip_address = false
    security_groups             = var.security_group_ids
    delete_on_termination       = true
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = var.volume_size
      volume_type           = "gp3"
      iops                  = 3000
      throughput            = 125
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      delete_on_termination = true
    }
  }

  user_data = base64encode(var.user_data)

  tag_specifications {
    resource_type = "instance"
    tags          = var.instance_tags
  }

  tag_specifications {
    resource_type = "volume"
    tags          = merge(var.instance_tags, { Backup = "true" })
  }

  tags = {
    Name = var.name
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_autoscaling_group" "this" {
  name                = var.name
  vpc_zone_identifier = var.subnet_ids
  min_size            = var.min_size
  max_size            = var.max_size
  desired_capacity    = var.desired_capacity

  health_check_type         = "EC2"
  health_check_grace_period = var.health_check_grace_period
  capacity_rebalance        = true
  termination_policies      = ["OldestLaunchTemplate", "AllocationStrategy", "Default"]

  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }

  target_group_arns = var.target_group_arns

  instance_refresh {
    strategy = "Rolling"
    triggers = ["launch_template"]

    preferences {
      min_healthy_percentage = 66
      instance_warmup        = var.health_check_grace_period
    }
  }

  enabled_metrics = [
    "GroupMinSize",
    "GroupMaxSize",
    "GroupDesiredCapacity",
    "GroupInServiceInstances",
    "GroupPendingInstances",
    "GroupTerminatingInstances",
    "GroupTotalInstances",
  ]

  dynamic "tag" {
    for_each = merge(var.instance_tags, { Name = var.name })
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [desired_capacity]
  }
}

resource "aws_autoscaling_policy" "cpu" {
  count = var.enable_cpu_scaling ? 1 : 0

  name                   = "${var.name}-cpu"
  autoscaling_group_name = aws_autoscaling_group.this.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    target_value = var.cpu_target

    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
  }
}
