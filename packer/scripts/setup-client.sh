#!/bin/bash
# ==============================================================================
# AMATERASU PACKER PROVISIONER - HASHISTACK CLIENT
# ==============================================================================
# This script executes during the Packer build phase to bake Nomad, Consul,
# Containerd, CNI Plugins, and the Nomad Containerd Driver natively into the AMI.
# ==============================================================================
# Enforce strict Bash execution: fail on errors, unset vars, and pipelined failures.
set -euo pipefail

echo ">>> Updating base OS packages..."
yum update -y

echo ">>> Importing HashiCorp GPG Keys..."
rpm --import "https://rpm.releases.hashicorp.com/gpg"

echo ">>> Adding HashiCorp RPM Repository..."
yum-config-manager --add-repo https://rpm.releases.hashicorp.com/AmazonLinux/hashicorp.repo

echo ">>> Installing HashiCorp Data Plane Binaries & Containerd..."
yum install -y consul nomad jq containerd boundary

echo ">>> Installing CNI Plugins..."
# Nomad natively requires CNI plugins to instantiate bridge networking for container jobs.
# CRITICAL: We explicitly retrieve and cryptographically verify the SHA256 sum.
CNI_VERSION="v1.6.2"
curl -sSL -o cni-plugins.tgz "https://github.com/containernetworking/plugins/releases/download/${CNI_VERSION}/cni-plugins-linux-arm64-${CNI_VERSION}.tgz"
curl -sSL -o cni-plugins.tgz.sha256 "https://github.com/containernetworking/plugins/releases/download/${CNI_VERSION}/cni-plugins-linux-arm64-${CNI_VERSION}.tgz.sha256"
# The official release file format requires formatting before check.
cat cni-plugins.tgz.sha256 | grep cni-plugins-linux-arm64 | sha256sum -c -

mkdir -p /opt/cni/bin
tar -Cxzvf /opt/cni/bin cni-plugins.tgz
rm -f cni-plugins.tgz cni-plugins.tgz.sha256

echo ">>> Installing Nomad-Driver-Containerd..."
# Installing the dedicated community plugin to bridge Nomad natively to Containerd.
NOMAD_DRIVER_VERSION="0.9.5"
mkdir -p /opt/nomad/data/plugins
curl -sSL -o nomad-driver-containerd.zip "https://github.com/Roblox/nomad-driver-containerd/releases/download/v${NOMAD_DRIVER_VERSION}/nomad-driver-containerd_${NOMAD_DRIVER_VERSION}_linux_arm64.zip"

unzip -o nomad-driver-containerd.zip -d /opt/nomad/data/plugins/
rm -f nomad-driver-containerd.zip

echo ">>> Configuring Containerd default wrapper..."
mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml

# Enable containerd so it boots autonomously alongside the OS.
systemctl enable containerd

echo ">>> Pre-creating systemd data directories..."
mkdir -p /opt/consul /etc/consul.d
mkdir -p /opt/nomad /etc/nomad.d

echo ">>> Client Packer Provisioning Complete."
