#!/bin/bash
# ==============================================================================
# AMATERASU PACKER PROVISIONER - HASHISTACK SERVER
# ==============================================================================
# This script executes during the Packer build phase inside a temporary public subnet.
# It reliably downloads and installs the fundamental HashiCorp server binaries
# into the image, enabling the final AMI to boot in a strictly Air-Gapped VPC.
# ==============================================================================
# Enforce strict Bash execution: fail on errors, unset vars, and pipelined failures.
set -euo pipefail

echo ">>> Updating base OS packages..."
yum update -y

echo ">>> Importing HashiCorp GPG Keys..."
# Authenticate the repository directly via HashiCorp's official GPG fingerprint
rpm --import "https://rpm.releases.hashicorp.com/gpg"

echo ">>> Adding HashiCorp RPM Repository..."
yum-config-manager --add-repo https://rpm.releases.hashicorp.com/AmazonLinux/hashicorp.repo

echo ">>> Installing HashiCorp Control Plane Binaries..."
# Installing the core 5 components of the control plane stack along with jq for JSON parsing.
# waypoint is not installed. It shared Boundary's database with TLS disabled.
yum install -y consul vault nomad boundary jq awscli amazon-cloudwatch-agent
install -d -m 0755 /opt/itachi /usr/local/sbin
curl -fsSL -o /opt/itachi/rds-global-bundle.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
chmod 0644 /opt/itachi/rds-global-bundle.pem

echo ">>> Pre-creating systemd data directories..."
mkdir -p /opt/consul /etc/consul.d
mkdir -p /opt/vault /etc/vault.d
mkdir -p /opt/nomad /etc/nomad.d
mkdir -p /opt/boundary /etc/boundary.d

echo ">>> Applying IPC Mlock capability for Vault..."
# Required to prevent Vault from dumping highly-sensitive memory secrets onto disk swap space.
VAULT_BIN=$(readlink -f $(command -v vault))
setcap cap_ipc_lock=+ep "${VAULT_BIN}"

echo ">>> Server Packer Provisioning Complete."
