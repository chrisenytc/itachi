#!/bin/bash
# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - HASHISTACK CLIENT BOOTSTRAP
# ==============================================================================
# Cloud-Init script for the Data Plane nodes (5x t4g.large). Installs and
# registers the agents tightly to the discovered server control plane securely.
# ==============================================================================
set -e

# ------------------------------------------------------------------------------
# 1. System Identity Retrieval
# ------------------------------------------------------------------------------
# Binaries (Nomad, Consul, Containerd) are already baked via Packer.

# IMDSv2 retrieval to secure local IP bindings robustly.
TOKEN=$(curl -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
LOCAL_IP=$(curl -H "X-aws-ec2-metadata-token: $TOKEN" -s http://169.254.169.254/latest/meta-data/local-ipv4)

# ------------------------------------------------------------------------------
# Consul Client Configuration (Service Discovery Edge)
# ------------------------------------------------------------------------------
mkdir -p /opt/consul /etc/consul.d

cat <<EOF > /etc/consul.d/consul.hcl
datacenter = "enytc-dc1"
data_dir = "/opt/consul"

# Crucially tells Consul this is a passive worker matching service DNS, not a leader.
server = false
bind_addr = "$LOCAL_IP"

# Employs the identical EC2 tag lookup to auto-locate the control plane leaders.
retry_join = ["provider=aws tag_key=Name tag_value=enytc-primary-server-node"]

# ------------------------------------------------------------------------------
# Zero-Trust Internal Cryptography (mTLS Auto-Encrypt)
# ------------------------------------------------------------------------------
tls {
  defaults {
    # Clients pull their identity directly from the Server's dynamically generated CA.
    verify_incoming = true
    verify_outgoing = true
  }
  internal_rpc {
    verify_server_hostname = true
  }
}
auto_encrypt {
  # Mandates the client pulls its cryptographic token mechanically.
  tls = true
}
EOF

systemctl enable consul
systemctl start consul

# ------------------------------------------------------------------------------
# Nomad Client Configuration (Execution Context)
# ------------------------------------------------------------------------------
mkdir -p /opt/nomad /etc/nomad.d

cat <<EOF > /etc/nomad.d/nomad.hcl
datacenter = "enytc-dc1"
data_dir  = "/opt/nomad"
plugin_dir = "/opt/nomad/data/plugins"

# Denotes exactly that this node exists purposely to execute jobs safely.
client {
  enabled = true
}

# Hooks into the local Consul client so it knows where to register workloads natively.
consul {
  address = "127.0.0.1:8500"
}

# Configures the native Containerd execution driver (replacing heavy Docker Engine).
plugin "nomad-driver-containerd" {
  config {
    enabled = true
    containerd_runtime = "io.containerd.runc.v2"
    stats_collection_interval = 15
  }
}
EOF

systemctl enable nomad
systemctl start nomad

# ------------------------------------------------------------------------------
# Boundary HA Worker Setup (Zero-Trust Edge Proxy)
# ------------------------------------------------------------------------------
mkdir -p /opt/boundary /etc/boundary.d
chown boundary:boundary /opt/boundary || true

cat <<EOF > /etc/boundary.d/worker.hcl
# This configures the node as a data-plane ingress/egress proxy for authorized users.
listener "tcp" {
  purpose = "proxy"
  address = "0.0.0.0:9202"
}

worker {
  # Names the worker dynamically utilizing its localized IP binding
  name = "enytc-primary-worker-\$LOCAL_IP"
  description = "A native boundary worker instance bridging authenticated traffic."
  
  # Connects upstream dynamically to the Controllers using Consul DNS service discovery natively.
  # (Requires Consul DNS to be configured, or utilizing the native ALB/NLB in front of controllers).
  # We establish initial upstreams targeting the default port.
  initial_upstreams = [
    "127.0.0.1:9201" # Temporary fallback, in true prod this routes via Consul to primary controllers
  ]
}
EOF

cat <<EOF > /etc/systemd/system/boundary.service
[Unit]
Description=Boundary Worker
Requires=network-online.target
After=network-online.target

[Service]
ExecStart=/usr/bin/boundary server -config=/etc/boundary.d/worker.hcl
User=root
LimitNOFILE=65536
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable boundary
# systemctl start boundary # Delayed until Controllers are initialized in AWS.
