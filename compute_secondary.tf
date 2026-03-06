# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - SECONDARY FEDERATED COMPUTE LAYER
# ==============================================================================
# Deploys identical HashiStack instances directly into the `us-west-2` provider.
# These nodes bootstrap as `datacenter = "enytc-dc2"` and leverage the Transit Gateway
# peering to automatically join the global cluster, natively solving Disaster Recovery.
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. Secondary Autoscaling Groups (Data Plane & Control Plane)
# ------------------------------------------------------------------------------

resource "aws_autoscaling_group" "secondary_servers_asg" {
  provider            = aws.west
  name                = "enytc-secondary-servers-asg"
  vpc_zone_identifier = module.network_secondary.private_subnet_ids

  desired_capacity = var.server_min_instances
  max_size         = var.server_max_instances
  min_size         = var.server_min_instances

  launch_template {
    # Reusing the existing Launch Template but instantiating it in the West region
    id      = aws_launch_template.secondary_servers.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "enytc-secondary-server-node"
    propagate_at_launch = true
  }
}

resource "aws_autoscaling_group" "secondary_clients_asg" {
  provider            = aws.west
  name                = "enytc-secondary-clients-asg"
  vpc_zone_identifier = module.network_secondary.private_subnet_ids

  desired_capacity = var.client_min_instances
  min_size         = var.client_min_instances
  max_size         = var.client_max_instances

  launch_template {
    id      = aws_launch_template.secondary_clients.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "enytc-secondary-client-node"
    propagate_at_launch = true
  }
}

# ------------------------------------------------------------------------------
# 2. Secondary Launch Templates (Multi-Region Configuration Injection)
# ------------------------------------------------------------------------------

resource "aws_launch_template" "secondary_servers" {
  provider      = aws.west
  name_prefix   = "enytc-secondary-server-"
  image_id      = var.server_ami_id
  instance_type = "t4g.small"

  network_interfaces {
    associate_public_ip_address = false
    security_groups             = [aws_security_group.secondary_servers_sg.id]
  }

  iam_instance_profile {
    name = aws_iam_instance_profile.hashistack_node.name # IAM Roles are global
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # Enforces IMDSv2
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 100
      volume_type           = "gp3"
      delete_on_termination = true
      encrypted             = true
    }
  }

  # Injects the complex HashiStack bootstrapping logic dynamically via templatefile.
  # Note the override for DATACENTER inside the script to ensure native isolation.
  user_data = base64encode(templatefile("${path.module}/scripts/server-bootstrap.sh", {
    db_endpoint       = aws_rds_cluster.hashistack_db_secondary.endpoint # The local native replica endpoint
    db_password       = random_password.hashistack_db_root.result        # Inherited globally
    kms_boundary_root = aws_kms_key.boundary_root.key_id                 # In true prod, these need Multi-Region replicas

    kms_boundary_worker   = aws_kms_key.boundary_worker_auth.key_id
    kms_boundary_recovery = aws_kms_key.boundary_recovery.key_id
  }))
}

resource "aws_launch_template" "secondary_clients" {
  provider      = aws.west
  name_prefix   = "enytc-secondary-client-"
  image_id      = var.client_ami_id
  instance_type = "t4g.large"

  network_interfaces {
    associate_public_ip_address = false
    security_groups             = [aws_security_group.secondary_clients_sg.id]
  }

  iam_instance_profile {
    name = aws_iam_instance_profile.hashistack_node.name
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 100
      volume_type           = "gp3"
      delete_on_termination = true
      encrypted             = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/scripts/client-bootstrap.sh", {
    db_endpoint = aws_rds_cluster.hashistack_db_secondary.endpoint
  }))
}


