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
yum install -y consul nomad jq containerd boundary awscli amazon-cloudwatch-agent

echo ">>> Installing CNI Plugins..."
# Nomad natively requires CNI plugins to instantiate bridge networking for container jobs.
# CRITICAL: We explicitly retrieve and cryptographically verify the SHA256 sum.
CNI_VERSION="v1.6.2"
curl -sSL -o cni-plugins.tgz "https://github.com/containernetworking/plugins/releases/download/${CNI_VERSION}/cni-plugins-linux-arm64-${CNI_VERSION}.tgz"
curl -sSL -o cni-plugins.tgz.sha256 "https://github.com/containernetworking/plugins/releases/download/${CNI_VERSION}/cni-plugins-linux-arm64-${CNI_VERSION}.tgz.sha256"
# The official release file format requires formatting before check.
# GitHub publishes the hash as "<hash>  <filename>" or as a bare hash.
awk '{print $1 "  cni-plugins.tgz"}' cni-plugins.tgz.sha256 | sha256sum -c -

mkdir -p /opt/cni/bin
tar -C /opt/cni/bin -xzf cni-plugins.tgz
rm -f cni-plugins.tgz cni-plugins.tgz.sha256

echo ">>> Installing Nomad-Driver-Containerd..."
# Installing the dedicated community plugin to bridge Nomad natively to Containerd.
NOMAD_DRIVER_VERSION="0.9.5"
# Refuse an unverified plugin. Export NOMAD_DRIVER_SHA256 from the release
# checksum before building. An empty value is a failed build, not a warning.
: "${NOMAD_DRIVER_SHA256:?Set NOMAD_DRIVER_SHA256 to the published sha256 of the containerd driver zip}"
mkdir -p /opt/nomad/data/plugins
curl -sSL -o nomad-driver-containerd.zip "https://github.com/Roblox/nomad-driver-containerd/releases/download/v${NOMAD_DRIVER_VERSION}/nomad-driver-containerd_${NOMAD_DRIVER_VERSION}_linux_arm64.zip"
echo "${NOMAD_DRIVER_SHA256}  nomad-driver-containerd.zip" | sha256sum -c -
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
