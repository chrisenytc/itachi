packer {
  required_plugins {
    amazon = {
      version = ">= 1.2.8"
      source  = "github.com/hashicorp/amazon"
    }
  }
}

variable "region" {
  type        = string
  default     = "us-east-1"
  description = "The AWS region to build the AMI in."
}

# ==============================================================================
# SOURCE: AWS EC2 EBS
# ==============================================================================
source "amazon-ebs" "server" {
  ami_name      = "itachi-hashistack-server-{{timestamp}}"
  instance_type = "t4g.small"
  region        = var.region
  ssh_username  = "ec2-user"

  # We fetch the exact same base ARM64 image we were previously using in Terraform.
  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-arm64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["amazon"]
  }

  tags = {
    Name        = "Amaterasu HashiStack Server"
    Environment = "Production"
    CreatedBy   = "Packer"
    Purpose     = "Control-Plane"
  }
}

# ==============================================================================
# BUILD PIPELINE
# ==============================================================================
build {
  sources = [
    "source.amazon-ebs.server"
  ]

  # Upload and execute our bash provisioning sequence
  provisioner "shell" {
    script          = "${path.root}/scripts/setup-server.sh"
    execute_command = "sudo -E sh -c '{{ .Vars }} {{ .Path }}'"
  }
}
