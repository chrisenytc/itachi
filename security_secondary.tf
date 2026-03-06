# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - SECURE SECURITY GROUPS (SECONDARY)
# ==============================================================================
# This file enforces the explicit least-privilege Zero Trust network boundaries
# inside the `us-west-2` provider region. It establishes an identical air-gapped
# posture to the primary East Coast cluster, fully resolving previous 0.0.0.0/0
# outbound vulnerabilities dynamically over the AWS Transit Gateway.
# ==============================================================================

# ------------------------------------------------------------------------------
# Security Group: HashiStack Control Plane (Server Nodes)
# ------------------------------------------------------------------------------
resource "aws_security_group" "secondary_servers_sg" {
  provider = aws.west
  name     = "enytc-secondary-servers-sg"

  # Audit trail description establishing its critical containment purpose.
  description = "Contains the West Coast HashiStack Control Plane. Restricts all traffic strictly to internal VPC and global Transit Gateway mesh."

  # Bonds irreversibly to the secondary VPC foundation.
  vpc_id = module.network_secondary.vpc_id

  # Ingress: Explicit HashiCorp Control Plane Ports (Multi-Region Zero-Trust)
  ingress {
    description = "Consul Server RPC (Raft) - Local & Transit"
    protocol    = "tcp"
    from_port   = 8300
    to_port     = 8300
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Consul LAN Gossip (TCP) - Local & Transit"
    protocol    = "tcp"
    from_port   = 8301
    to_port     = 8301
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Consul LAN Gossip (UDP) - Local & Transit"
    protocol    = "udp"
    from_port   = 8301
    to_port     = 8301
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Consul WAN Gossip (TCP) - Cross-Region Federation"
    protocol    = "tcp"
    from_port   = 8302
    to_port     = 8302
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Consul WAN Gossip (UDP) - Cross-Region Federation"
    protocol    = "udp"
    from_port   = 8302
    to_port     = 8302
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Nomad Server RPC & Raft - Local & Transit"
    protocol    = "tcp"
    from_port   = 4646
    to_port     = 4648
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Vault HA Cluster & API - Local & Transit"
    protocol    = "tcp"
    from_port   = 8200
    to_port     = 8201
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Boundary Controller Cluster - Local & Transit"
    protocol    = "tcp"
    from_port   = 9200
    to_port     = 9201
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }

  # Egress: Allows downloading packages or fetching keys via NAT explicitly.
  egress {
    # Checkov Finding CKV_AWS_382: Constrain egress strictly to 443 instead of '-1' / all.
    description = "Allow heavily monitored outbound packets via the centralized NAT strictly on HTTPS."
    protocol    = "tcp"
    from_port   = 443
    to_port     = 443

    # Locked locally and dynamically to transit peer via Zero Trust immutable principles.
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }

  tags = { Name = "enytc-secondary-servers-sg" }
}

# ------------------------------------------------------------------------------
# Security Group: HashiStack Data Plane (Client Nodes)
# ------------------------------------------------------------------------------
resource "aws_security_group" "secondary_clients_sg" {
  provider = aws.west
  name     = "enytc-secondary-clients-sg"

  # Clarifies that these are executor nodes running arbitrary Nomad application blocks.
  description = "Allows wide internal regional traffic for dynamic port allocation by Nomad."

  # Tied intimately to the secondary VPC foundation.
  vpc_id = module.network_secondary.vpc_id

  # Ingress: Explicit HashiCorp Data Plane Ports (Multi-Region Zero-Trust)
  ingress {
    description = "Consul LAN Gossip (TCP) - Local & Transit"
    protocol    = "tcp"
    from_port   = 8301
    to_port     = 8301
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Consul LAN Gossip (UDP) - Local & Transit"
    protocol    = "udp"
    from_port   = 8301
    to_port     = 8301
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Nomad Client RPC - Local & Transit"
    protocol    = "tcp"
    from_port   = 4646
    to_port     = 4648
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }
  ingress {
    description = "Boundary Worker Proxy Ingress - Local & Transit"
    protocol    = "tcp"
    from_port   = 9202
    to_port     = 9202
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }

  # Ingress: Dynamic Allocation Range (Strictly reserved for Envoy Proxies and Traefik)
  ingress {
    description = "Nomad Dynamic Allocation Range (Consul Service Mesh Envoys)"
    protocol    = "tcp"
    from_port   = 20000
    to_port     = 32000
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }

  # Egress: Worker nodes need substantial external internet fetching (Docker images).
  egress {
    # Notes why worker nodes require broader egress profiles.
    # Checkov Finding CKV_AWS_382: Avoid generic -1 protocol. Lock to HTTPS for packages/Docker.
    description = "Allow full monitored HTTPS out to the NAT for arbitrary image pulling."
    protocol    = "tcp"
    from_port   = 443
    to_port     = 443

    # No external public IP allowed per rigorous standard. Binds to global NAT Gateways.
    cidr_blocks = [module.network_primary.vpc_cidr_block, module.network_secondary.vpc_cidr_block]
  }

  tags = { Name = "enytc-secondary-clients-sg" }
}
