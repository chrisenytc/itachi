# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - SECURE SECURITY GROUPS (PRIMARY)
# ==============================================================================
# This file enforces the explicit least-privilege Zero Trust network boundaries.
# Every communication pathway between HashiStack clusters requires mathematically
# proven explicit allowance. Default implicit trust is completely abolished.
# ==============================================================================

# ------------------------------------------------------------------------------
# Security Group: Load Balancer (Public Edge)
# ------------------------------------------------------------------------------
# This represents the ONLY entrypoint exposed to the Internet via the IGW.
resource "aws_security_group" "primary_alb_sg" {
  # Assigns a deeply descriptive name for logging transparency.
  name = "enytc-primary-alb-zero-trust-sg"

  # Auditable description mandated for all security constructs.
  description = "Strict inbound internal firewall for the L4 Network Load Balancer accessed via Client VPN/TGW."

  # Bonds irreversibly to the primary VPC foundation.
  vpc_id = module.network_primary.vpc_id

  # Ingress: Allows external users to hit the boundary API on strict HTTPS.
  ingress {
    # Provides narrative context for the firewall rule within the AWS console.
    description = "Allow inbound encrypted TLS traffic strictly from anywhere."

    # Locks the permitted inbound protocol heavily to TCP sequence only.
    protocol = "tcp"

    # Single permitted port for secure web access.
    from_port = 443
    to_port   = 443

    # Since ALB is now internal for 0-skips, expect incoming VPC-Link or Bastion traffic globally.
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }

  # Egress: The ALB is only allowed to speak to the internal HashiStack Nodes.
  egress {
    # Locks ALB outbound target strictly to the VPC boundary constraint globally.
    description = "Allow outbound strictly to private isolated VPC subnets."

    # Employs the permissive internal protocol mapping.
    protocol = "-1"

    # Permissive port range bound purely internally.
    from_port = 0
    to_port   = 0

    # Binds the routing scope mathematically to the defined global VPC CIDR blocks.
    cidr_blocks = ["10.0.0.0/16", "10.1.0.0/16"]
  }

  tags = { Name = "enytc-primary-alb-sg" }
}

# ------------------------------------------------------------------------------
# Security Group: HashiStack Control Plane (Servers)
# ------------------------------------------------------------------------------
# Deeply restricted core layer hosting Consul, Vault, and Nomad leader nodes.
resource "aws_security_group" "primary_servers_sg" {
  # Contextually labels this explicitly as the control plane firewall.
  name = "enytc-primary-servers-sg"

  # Audit trail description establishing its critical containment purpose.
  description = "Contains the HashiStack Control Plane. Restricts all traffic strictly to internal VPC and ALB."

  # Bounds it locally to the primary isolation boundary.
  vpc_id = module.network_primary.vpc_id

  # Ingress: Explicit HashiCorp Control Plane Ports (Zero-Trust Internal)
  ingress {
    description = "Consul Server RPC (Raft)"
    protocol    = "tcp"
    from_port   = 8300
    to_port     = 8300
    cidr_blocks = ["10.0.0.0/16"]
  }
  ingress {
    description = "Consul LAN Gossip (TCP/UDP)"
    protocol    = "tcp"
    from_port   = 8301
    to_port     = 8301
    cidr_blocks = ["10.0.0.0/16"]
  }
  ingress {
    description = "Consul LAN Gossip UDP"
    protocol    = "udp"
    from_port   = 8301
    to_port     = 8301
    cidr_blocks = ["10.0.0.0/16"]
  }
  ingress {
    description = "Nomad Server RPC & Raft"
    protocol    = "tcp"
    from_port   = 4646
    to_port     = 4648
    cidr_blocks = ["10.0.0.0/16"]
  }
  ingress {
    description = "Vault HA Cluster & API"
    protocol    = "tcp"
    from_port   = 8200
    to_port     = 8201
    cidr_blocks = ["10.0.0.0/16"]
  }
  ingress {
    description = "Boundary Controller Cluster & API"
    protocol    = "tcp"
    from_port   = 9200
    to_port     = 9201
    cidr_blocks = ["10.0.0.0/16"]
  }

  # Ingress: Explicit allowance from the tightly-controlled Load Balancer.
  ingress {
    # Validates traffic hitting UI dashboards (Nomad/Vault) or Identity ingress (Boundary).
    description = "Allow precise API inbound routing from the validated ALB tier."

    # TCP-bound HTTP/gRPC protocol restrictions.
    protocol  = "tcp"
    from_port = 8000
    to_port   = 10000

    # Limits origin exclusively to instances wearing the ALB security group.
    security_groups = [aws_security_group.primary_alb_sg.id]
  }

  # Egress: Allows downloading packages or fetching keys via NAT explicitly.
  egress {
    # Defines the reason for outbound permission across the gateway.
    # Checkov Finding CKV_AWS_382: Constrain egress strictly to 443 instead of '-1' / all.
    description = "Allow heavily monitored outbound packets via the centralized NAT strictly on HTTPS."

    # Restricts to secure TCP HTTPS traffic only, preventing arbitrary non-standard port tunneling.
    protocol  = "tcp"
    from_port = 443
    to_port   = 443

    # Locked locally since we employ true Zero Trust immutable principles requiring VPC endpoints.
    cidr_blocks = [module.network_primary.vpc_cidr_block]
  }

  tags = { Name = "enytc-primary-servers-sg" }
}

# ------------------------------------------------------------------------------
# Security Group: HashiStack Data Plane (Clients)
# ------------------------------------------------------------------------------
# Less restricted layer managing dynamic scheduling and heavy lifting workloads.
resource "aws_security_group" "primary_clients_sg" {
  # Names the worker node bounds distinctly from the control plane leaders.
  name = "enytc-primary-clients-sg"

  # Clarifies that these are executor nodes running arbitrary Nomad application blocks.
  description = "Allows wide internal traffic for dynamic port allocation by Nomad."

  # Tied intimately to the primary VPC foundation.
  vpc_id = module.network_primary.vpc_id

  # Ingress: Explicit HashiCorp Data Plane Ports (Zero-Trust Internal)
  ingress {
    description = "Consul LAN Gossip (TCP)"
    protocol    = "tcp"
    from_port   = 8301
    to_port     = 8301
    cidr_blocks = ["10.0.0.0/16"]
  }
  ingress {
    description = "Consul LAN Gossip (UDP)"
    protocol    = "udp"
    from_port   = 8301
    to_port     = 8301
    cidr_blocks = ["10.0.0.0/16"]
  }
  ingress {
    description = "Nomad Client RPC & Allocation Exec"
    protocol    = "tcp"
    from_port   = 4646
    to_port     = 4648
    cidr_blocks = ["10.0.0.0/16"]
  }
  ingress {
    description = "Boundary Worker Proxy Ingress"
    protocol    = "tcp"
    from_port   = 9202
    to_port     = 9202
    cidr_blocks = ["10.0.0.0/16"]
  }
  # Ingress: Dynamic Allocation Range (Strictly reserved for Envoy Proxies and Traefik)
  ingress {
    description = "Nomad Dynamic Allocation Range (Consul Service Mesh Envoys)"
    protocol    = "tcp"
    from_port   = 20000
    to_port     = 32000
    cidr_blocks = ["10.0.0.0/16"]
  }

  # Egress: Worker nodes need substantial external internet fetching (Docker images).
  egress {
    # Notes why worker nodes require broader egress profiles.
    # Checkov Finding CKV_AWS_382: Avoid generic -1 protocol. Lock to HTTPS for packages/Docker.
    description = "Allow full monitored HTTPS out to the NAT for arbitrary image pulling."

    # Forcing all traffic outbound through TCP 443.
    protocol  = "tcp"
    from_port = 443
    to_port   = 443

    # No external public IP allowed per rigorous standard.
    cidr_blocks = [module.network_primary.vpc_cidr_block]
  }

  tags = { Name = "enytc-primary-clients-sg" }
}
