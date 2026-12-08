# ==============================================================================
# ITACHI INFRASTRUCTURE PRODUCTION - HASHISTACK PACKER TEMPLATE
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

variable "ssh_cidr" {
  type        = string
  description = "CIDR allowed to SSH into the temporary build instance. Required. There is no 0.0.0.0/0 default."
}

variable "ami_prefix" {
  type    = string
  default = "itachi-hashistack"
}

# ------------------------------------------------------------------------------
# Security Hardened Source Blocks
# ------------------------------------------------------------------------------

source "amazon-ebs" "server" {
  ami_name                                  = "${var.ami_prefix}-server-{{timestamp}}"
  instance_type                             = "m7g.large"
  region                                    = var.aws_region
  encrypt_boot                              = true
  imds_support                              = "v2.0"
  temporary_security_group_source_cidrs     = [var.ssh_cidr]
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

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
    OS      = "AmazonLinux-2023-ARM64"
  }
}

source "amazon-ebs" "client" {
  ami_name                                  = "${var.ami_prefix}-client-{{timestamp}}"
  instance_type                             = "m7g.large"
  region                                    = var.aws_region
  encrypt_boot                              = true
  imds_support                              = "v2.0"
  temporary_security_group_source_cidrs     = [var.ssh_cidr]
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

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
    OS      = "AmazonLinux-2023-ARM64"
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

  provisioner "file" {
    only        = ["amazon-ebs.server"]
    source      = "${path.root}/../scripts/server-bootstrap.sh"
    destination = "/tmp/server-bootstrap.sh"
  }

  provisioner "shell" {
    only = ["amazon-ebs.server"]
    inline = [
      "sudo mv /tmp/server-bootstrap.sh /usr/local/sbin/server-bootstrap.sh",
      "sudo chmod 0755 /usr/local/sbin/server-bootstrap.sh",
    ]
  }

  # 2. Execute Client Provisioning (Data Plane)
  provisioner "shell" {
    only   = ["amazon-ebs.client"]
    script = "./scripts/setup-client.sh"
  }

  provisioner "file" {
    only        = ["amazon-ebs.client"]
    source      = "${path.root}/../scripts/client-bootstrap.sh"
    destination = "/tmp/client-bootstrap.sh"
  }

  provisioner "shell" {
    only = ["amazon-ebs.client"]
    inline = [
      "sudo mv /tmp/client-bootstrap.sh /usr/local/sbin/client-bootstrap.sh",
      "sudo chmod 0755 /usr/local/sbin/client-bootstrap.sh",
    ]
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
