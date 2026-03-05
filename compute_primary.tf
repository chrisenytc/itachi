# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - COMPUTE AUTOSCALING (PRIMARY)
# ==============================================================================
# This file defines the core Auto Scaling Groups (ASGs) for the AWS environment.
# We explicitly segment compute into 'Servers' (Control Plane) and 'Clients' (Data Plane).
# Following requirements, Servers run 3x t4g.small and Clients run 5x t4g.large.
# Instances are deployed rigidly into isolated private subnets.
# ==============================================================================

# ------------------------------------------------------------------------------
# AMI Data Sources (Native HashiStack Custom Images)
# ------------------------------------------------------------------------------
# We dynamically fetch the latest secure images built by our local Packer pipeline.
# These AMIs inherently contain all necessary binaries locally, bypassing the
# need for outbound internet egress completely during scaling events.
# (Removed data "aws_ami" blocks to enforce deterministic decoupled AMIs)

# ------------------------------------------------------------------------------
# Server (Control Plane) Launch Template
# ------------------------------------------------------------------------------
# Defines the immutable configuration payload for booting new HashiStack leaders.
resource "aws_launch_template" "primary_servers" {
  # Names the template descriptively for easy version tracking in AWS.
  name_prefix = "enytc-server-template-"

  # Attaches the organically built ARM64 Custom HashiStack Server image ID natively.
  image_id = var.server_ami_id

  # Fulfills user requirement: "Servers will use ec2 3x t4g.small"
  instance_type = "t4g.small"

  # Applies the heavily restricted server boundary firewall explicitly.
  vpc_security_group_ids = [aws_security_group.primary_servers_sg.id]

  # Configuration for the root disk volumes.
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      # Utilizing gp3 for consistent baseline IOPS crucial for Vault/Consul IO syncs.
      volume_size = 50
      volume_type = "gp3"

      # CRITICAL: Ensures disk encryption at rest via KMS by default.
      encrypted             = true
      delete_on_termination = true
    }
  }

  # Injects the complex HashiStack bootstrapping logic dynamically via templatefile.
  # This rigidly binds the newly provisioned RDS and KMS coordinates into the startup routine.
  user_data = base64encode(templatefile("${path.module}/scripts/server-bootstrap.sh", {
    db_endpoint           = aws_rds_cluster.hashistack_db.endpoint
    db_password           = random_password.hashistack_db_root.result
    kms_boundary_root     = aws_kms_key.boundary_root.key_id
    kms_boundary_worker   = aws_kms_key.boundary_worker_auth.key_id
    kms_boundary_recovery = aws_kms_key.boundary_recovery.key_id
  }))

  # Attaches the IAM profile required to survey the AWS API for Consul auto-clustering.
  iam_instance_profile {
    name = aws_iam_instance_profile.hashistack_node.name
  }

  # Captures AWS Session Manager context by ensuring instances mandate IMDSv2.
  # This defends heavily against SSRF (Server Side Request Forgery) attacks.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # Enforces IMDSv2
    http_put_response_hop_limit = 1
  }

  tags = { Name = "enytc-launch-template-servers" }
}

# ------------------------------------------------------------------------------
# Server (Control Plane) Auto Scaling Group
# ------------------------------------------------------------------------------
# Provisions and heals the 3 expected control plane instances automatically.
resource "aws_autoscaling_group" "primary_servers_asg" {
  # Descriptively naming the ASG for CloudWatch dashboard metrics clarity.
  name = "enytc-primary-servers-asg"

  # Bounds the ASG solely within the zero-trust private network layer.
  vpc_zone_identifier = module.network_primary.private_subnet_ids

  # Nomad Control plane expects exactly 3 or 5 for strict Raft Quorum matching
  desired_capacity    = var.server_min_instances
  max_size            = var.server_max_instances
  min_size            = var.server_min_instances

  # Hooking up the immutable launch template configuration.
  launch_template {
    id = aws_launch_template.primary_servers.id
    # Requires ASG to utilize the most up-to-date version of the template automatically.
    version = "$Latest"
  }

  # Propagates naming dynamically to every spawned EC2 instance.
  tag {
    key                 = "Name"
    value               = "enytc-primary-server-node"
    propagate_at_launch = true
  }
}

# ------------------------------------------------------------------------------
# Client (Data Plane/Workers) Launch Template
# ------------------------------------------------------------------------------
# Outlines the configuration for the heavy-lifting Nomad nodes.
resource "aws_launch_template" "primary_clients" {
  name_prefix = "enytc-client-template-"
  image_id    = var.client_ami_id

  # Fulfills user requirement: "Clients/Nodes will use ec2 5x t4g.large"
  instance_type = "t4g.large"

  # Attaches the worker-specific firewall definitions explicitly.
  vpc_security_group_ids = [aws_security_group.primary_clients_sg.id]

  # Worker nodes require substantially more local disk cache for Docker container imaging.
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      # Expanding capacity natively to prevent Node out-of-disk events during scaling.
      volume_size = 100
      volume_type = "gp3"

      # Storage encryption remains enforced for compliance parameters.
      encrypted             = true
      delete_on_termination = true
    }
  }

  # Injects the worker orchestration execution payload directly into boot natively using templatefile.
  user_data = base64encode(templatefile("${path.module}/scripts/client-bootstrap.sh", {
    db_endpoint = aws_rds_cluster.hashistack_db.endpoint # Useful if clients need Waypoint or remote discovery
  }))

  # Applies the shared structural identity so clients can find the server leaders.
  iam_instance_profile {
    name = aws_iam_instance_profile.hashistack_node.name
  }

  # Repeating the IMDSv2 SSRF mitigation defensively.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  tags = { Name = "enytc-launch-template-clients" }
}

# ------------------------------------------------------------------------------
# Client (Data Plane/Workers) Auto Scaling Group
# ------------------------------------------------------------------------------
# Distributes worker resources linearly across the private availability zones.
resource "aws_autoscaling_group" "primary_clients_asg" {
  name = "enytc-primary-clients-asg"

  # Deploying into our mathematically isolated private bounds.
  vpc_zone_identifier = module.network_primary.private_subnet_ids

  # Requirement check: "Clients/Nodes will use ec2 5x"
  # This provides the vast pool of execution contexts across regions.
  desired_capacity = var.client_min_instances # Nomad AutoScaler will mutate this up to max
  min_size         = var.client_min_instances
  max_size         = var.client_max_instances

  launch_template {
    id      = aws_launch_template.primary_clients.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "enytc-primary-client-node"
    propagate_at_launch = true
  }
}
