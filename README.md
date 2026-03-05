# Izanami (Enytc Production Infrastructure)

This repository contains the authoritative, production-grade infrastructure as code (IaC) for Enytc's overarching platform ecosystem. 

## Architectural Philosophy
The Izanami architecture enforces absolute **Zero-Trust** network security, high-availability multi-region active-active federation, and impenetrable secret management via HashiCorp technologies.

Core principles:
- **Immutable Infrastructure**: Nodes are dynamically bootstrapped as Packer-built AMIs.
- **Zero-Trust Networking**: All internal traffic is cryptographically isolated via Consul Service Mesh (mTLS) and explicit Consul Intentions. Broad VPC trust is strictly mathematically prohibited.
- **Dynamic Secret Injection**: Vault tightly binds credentials directly into memory using workload-identity execution logic. No static API keys or passwords ever touch the disk.
- **Identity-Aware Access**: All administrative access is tunneled natively through HashiCorp Boundary proxies, eradicating the need for bastions, VPNs, or traditional SSH keys.

## Folder Structure

```text
/izanami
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
│   ├── consul_*.tf   # Consul Service Mesh Intentions (Zero-Trust mTLS)
│   └── loadbal*.tf   # External Load Balancing configurations (NLB/ALB)
└── README.md         # Documentation
```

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
