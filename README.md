# Izanami (Enytc Production Infrastructure)

This repository contains the authoritative, production-grade infrastructure as code (IaC) for Enytc's overarching platform ecosystem. 

## Architectural Philosophy
The Izanami architecture enforces absolute **Zero-Trust** network security, high-availability multi-region active-active federation, and impenetrable secret management via HashiCorp technologies.

Core principles:
- **Immutable Infrastructure**: Nodes are dynamically bootstrapped as Packer-built AMIs.
- **Multi-Region Active-Active**: Fully redundant federation across `us-east-1` (Primary) and `us-west-2` (Secondary) with global state replication.
- **Zero-Trust Networking**: All internal traffic is cryptographically isolated via Consul Service Mesh (mTLS) and explicit Consul Intentions. Broad VPC trust is strictly mathematically prohibited.
- **Dynamic Secret Injection**: Vault tightly binds credentials directly into memory using workload-identity execution logic. No static API keys or passwords ever touch the disk.
- **Identity-Aware Access**: All administrative access is tunneled natively through HashiCorp Boundary proxies, eradicating the need for bastions, VPNs, or traditional SSH keys.
- **Global State Management**: Distributed high-availability backend powered by Aurora PostgreSQL Serverless v2 with Global Cluster replication for Boundary and Waypoint.

## Compliance & Security
This infrastructure is architected to meet and maintain **SOC 2 Type II** compliance standards through rigorous automated controls:

- **Threat Detection**: AWS GuardDuty is deployed across all regions to continuously monitor VPC Flow Logs, CloudTrail, and DNS logs for malicious activity.
- **Data Protection**: Native AWS Backup framework guarantees immutable snapshot lifecycles across all regional state resources (Aurora, etc.).
- **Disaster Recovery**: Cross-Region Replication (CRR) is explicitly configured for S3 storage to ensure data durability and rapid failover capabilities.
- **Vulnerability Management**: Continuous auditing and automated remediation of infrastructure-level vulnerabilities (aligned with Checkov CKV standards).

## Folder Structure

```text
/izanami
├── .github/          # CI/CD Workflows (Terraform automation)
├── jobs/             # Nomad Cluster Jobs (Envoy proxy isolated)
│   ├── gateways/     # Edge API and Webhook endpoints (GraphQL, Webhooks)
│   ├── grpc/         # Internal gRPC Microservices (Auth, Payment Rails, Wallet)
│   └── system/       # System-level Services (Traefik, Autoscaler, Internal UI)
├── modules/          # Reusable Terraform Modules
│   └── network/      # Core AWS Network components (VPCs, Subnets, etc.)
├── packer/           # Immutable Machine Image Definitions (AMIs)
│   ├── scripts/      # OS-level Provisioning Scripts
│   └── *.pkr.hcl     # Packer definitions for HashiStack Server/Client AMIs
├── scripts/          # Node Bootstrap & Cloud-Init Logic
│   ├── client-bootstrap.sh # Setup for Nomad/Consul Client agents
│   └── server-bootstrap.sh # Setup for Nomad/Consul/Vault Server cluster
├── *.tf              # Core IaC State & Infrastructure Declarations
│   ├── network*.tf   # Global Networking (Transit Gateway, VPC peering)
│   ├── security*.tf  # Strict Firewalls, Security Groups, IAM Auth
│   ├── compute*.tf   # ASGs and EC2 deployments for multi-region HA
│   ├── vault_*.tf    # Vault Secret Engines, Policies, and Workload Identity
│   ├── boundary_*.tf # HashiCorp Boundary Targets, RBAC, and proxies
│   ├── boundary_waypoint.tf # Global HA Database and KMS for Boundary/Waypoint
│   ├── consul_*.tf   # Consul Service Mesh Intentions (Zero-Trust mTLS)
│   ├── loadbal*.tf   # External Load Balancing configurations (NLB/ALB)
│   ├── aws_backup.tf # Immutable Backup Policies (SOC 2 Compliance)
│   ├── s3_replication.tf # Cross-Region Replication (CRR) for S3
│   ├── security_monitoring.tf # AWS GuardDuty Threat Detection
│   └── outputs.tf    # Terraform Outputs for dynamic tool integration
├── Makefile          # Developer Workflow Wrapper (Boundary tunnels)
└── README.md         # Documentation
```

## Developer Workflow
Direct access to internal infrastructure is prohibited. Developers must use the provided `Makefile` to establish secure tunnels via HashiCorp Boundary.

### Prerequisites
1. Install [Boundary CLI](https://www.boundaryproject.io/downloads).
2. Authenticate with the Boundary controller: `boundary authenticate`.

### Common Commands
- **Establish SSH Tunnel**: `make ssh` (Connects to a random available EC2 instance)
- **Target Specific Host**: `make ssh HOST_ID=h_1234567890`
- **Access Internal UIs**: `make uis` (Proxies the Nomad, Consul, and Vault UIs to your local machine via Traefik)

## Cloudflare Routing Integration
Traefik is explicitly configured via boundary conditions mapping the native Domain / Path parameters to internal containers:
- `skynet.enytc.com/wealth/graphql` -> Handled exclusively by `graphql.nomad.hcl`
- `skynet.enytc.com/wealth/webhooks` -> Handled exclusively by `webhooks.nomad.hcl`

To establish exterior routing, simply point the `skynet` Cloudflare CNAME record to the generated AWS Network Load Balancer (NLB) DNS aliases.

## Intellectual Property & License
This repository is strictly private and highly confidential.

All source code, architectural patterns, proprietary code, and intellectual property contained within this repository belong exclusively to Enytc Corporation.

No External Sharing: Under no circumstances should any portion of this repository, including code snippets, configuration files, or documentation, be shared, distributed, or discussed with anyone outside of the authorized engineering organization.
No Open Source Usage: This code is strictly proprietary. It is not licensed for open-source use, modification, or redistribution.
Legal Enforcement: Any unauthorized access, copying, or dissemination of this intellectual property will be treated as a severe breach of confidentiality and is subject to immediate legal action.
By accessing this repository, you acknowledge and agree to abide by these strict confidentiality terms.

© Copyright 2026 Enytc Corporation. All Rights Reserved.
