# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - HASHISTACK PACKER TEMPLATE
# ==============================================================================
# Unified, deterministic Builder for the Immutable Infrastructure pipeline.
# Compiles both 'Server' (Control Plane) and 'Client' (Data Plane) AMIs natively.
# ==============================================================================

packer {
  required_plugins {
    amazon = {
      version = ">= 1.2.8"
      source  = "github.com/hashicorp/amazon"
    }
  }
}

# ------------------------------------------------------------------------------
# Variables (Injected by CI/CD Pipeline)
# ------------------------------------------------------------------------------

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "ami_prefix" {
  type    = string
  default = "enytc-hashistack"
}

# ------------------------------------------------------------------------------
# Security Hardened Source Blocks
# ------------------------------------------------------------------------------

source "amazon-ebs" "server" {
  ami_name      = "${var.ami_prefix}-server-{{timestamp}}"
  instance_type = "t4g.small" # Matches Terraform Control Plane expectations
  region        = var.aws_region

  # Source the latest vetted Amazon Linux 2023 ARM64 image dynamically.
  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-arm64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["137112412989"] # Amazon AL2023 verified owner ID
  }

  ssh_username = "ec2-user"

  tags = {
    Name    = "${var.ami_prefix}-server"
    Purpose = "Control-Plane"
    OS      = "Ubuntu-24.04-ARM64"
  }
}

source "amazon-ebs" "client" {
  ami_name      = "${var.ami_prefix}-client-{{timestamp}}"
  instance_type = "t4g.large" # Matches Terraform Data Plane expectations
  region        = var.aws_region

  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-arm64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["137112412989"]
  }

  ssh_username = "ec2-user"

  tags = {
    Name    = "${var.ami_prefix}-client"
    Purpose = "Data-Plane"
    OS      = "Ubuntu-24.04-ARM64"
  }
}

# ------------------------------------------------------------------------------
# Build Specifications
# ------------------------------------------------------------------------------

build {
  name = "hashistack-unified"

  sources = [
    "source.amazon-ebs.server",
    "source.amazon-ebs.client"
  ]

  # 1. Execute Server Provisioning (Control Plane)
  provisioner "shell" {
    only   = ["amazon-ebs.server"]
    script = "./scripts/setup-server.sh"
  }

  # 2. Execute Client Provisioning (Data Plane)
  provisioner "shell" {
    only   = ["amazon-ebs.client"]
    script = "./scripts/setup-client.sh"
  }

  # 3. OS/AMI Cleanup across both platforms
  provisioner "shell" {
    inline = [
      "echo '--- Purging temporary Packer files ---'",
      "sudo yum clean all",
      "sudo rm -rf /tmp/*"
    ]
  }
}
