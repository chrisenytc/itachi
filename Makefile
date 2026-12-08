# ==============================================================================
# ITACHI INFRASTRUCTURE PRODUCTION - BOUNDARY COMMANDS
# ==============================================================================
# This Makefile acts as a simplified wrapper around the HashiCorp Boundary CLI.
# Given the Zero-Trust architecture of the Itachi infrastructure, direct access
# (such as standard SSH or direct UI port exposure) is strictly prohibited.
# 
# How it works:
# These commands bridge your authenticated local machine session to the remote
# secure network via an encrypted tunnel through Boundary proxies.
#
# Requirements:
# 1. You must have the HashiCorp Boundary CLI installed natively.
# 2. You must be actively authenticated (`boundary authenticate`).
# 3. You need the target IDs dynamically provisioned by Terraform.
# ==============================================================================

# ------------------------------------------------------------------------------
# Default variables initialization
# These can be overridden via command line parameters, e.g:
# make ssh TARGET_ID=ttcp_123456789 USER=ec2-user
# ------------------------------------------------------------------------------

# The authenticated user identity connecting to the EC2 instances.
# Defaults to `ec2-user` standard for Amazon Linux AMIs.
USER ?= ec2-user

# The Boundary Target ID you are pointing the tunnel towards.
TARGET_ID ?= ""

# The specific EC2 Host ID you are targeting within the Target Pool (Optional).
# If omitted, Boundary load balances the SSH connection to any available healthy node.
HOST_ID ?= ""

.PHONY: help ssh uis

help:
	@echo "Itachi Boundary Interaction Wrapper"
	@echo "=================================="
	@echo "Usage:"
	@echo "  make ssh [USER=<username>] [HOST_ID=<host-id>] - Tunnel an SSH session into an EC2 instance."
	@echo "  make uis                                       - Open a local proxy to the Internal HashiStack UIs."
	@echo ""
	@echo "Examples:"
	@echo "  make ssh                                       - Connects to a random available EC2 instance in the pool."
	@echo "  make ssh USER=admin                            - Connects to a random EC2 instance as 'admin'."
	@echo "  make ssh HOST_ID=h_1234567890                  - Connects directly to a specific EC2 instance."
	@echo "  make uis                                       - Proxies port 8080 to the internal Traefik proxy."

# ------------------------------------------------------------------------------
# Target: ssh
# ------------------------------------------------------------------------------
# Why it is implemented this way:
# We bypass the standard SSH daemon and instead utilize Boundary's native protocol.
# This target executes `terraform output` dynamically to locate the correct
# Target ID provisioned in the state file.
# Once located, it calls `boundary connect ssh` which securely wraps the SSH
# stream through the authenticated Boundary connection.
# If a specific HOST_ID is provided, it pins the tunnel to that exact EC2 node.
ssh:
	@echo "Fetching Secure SSH Target ID from Terraform..."
	$(eval TARGET_ID := $(shell terraform -chdir=control-plane output -raw ssh_clients_target_id))
	@if [ -z "$(TARGET_ID)" ]; then \
		echo "CRITICAL: Could not fetch 'secure_ssh_target_id' from Terraform. Run 'terraform apply' first."; \
		exit 1; \
	fi
	@if [ -n "$(HOST_ID)" ]; then \
		echo "Initiating Zero-Trust SSH tunnel to specific host $(HOST_ID) via target $(TARGET_ID) as $(USER)..."; \
		boundary connect ssh -target-id $(TARGET_ID) -host-id $(HOST_ID) -username $(USER); \
	else \
		echo "Initiating Zero-Trust SSH tunnel to random available host in target $(TARGET_ID) as $(USER)..."; \
		boundary connect ssh -target-id $(TARGET_ID) -username $(USER); \
	fi

# ------------------------------------------------------------------------------
# Target: uis
# ------------------------------------------------------------------------------
# Why it is implemented this way:
# The internal UIs (Nomad, Consul, Vault, etc.) are hosted strictly behind an
# internal Traefik proxy and have no public internet exposure.
# This target executes `terraform output` dynamically to locate the correct
# Target ID provisioned in the state file.
# Calling `boundary connect` acts as a reverse proxy, opening an ephemeral port
# on your `127.0.0.1` binding that tunnels the HTTP traffic securely into the VPC.
# This prevents opening dangerous wildcards or relying on legacy enterprise VPNs.
uis:
	@echo "Fetching Internal UIs Target ID from Terraform..."
	$(eval TARGET_ID := $(shell terraform -chdir=control-plane output -raw internal_ui_target_id))
	@if [ -z "$(TARGET_ID)" ]; then \
		echo "CRITICAL: Could not fetch 'internal_ui_target_id' from Terraform. Run 'terraform apply' first."; \
		exit 1; \
	fi
	@echo "Opening local reverse proxy tunnel to HashiStack UIs via $(TARGET_ID)..."
	boundary connect -target-id $(TARGET_ID)
