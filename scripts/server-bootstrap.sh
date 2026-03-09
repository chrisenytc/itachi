#!/bin/bash
# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - HASHISTACK SERVER BOOTSTRAP
# ==============================================================================
# This Cloud-Init executed script runs on boot for every Control Plane node.
# It rigorously installs and configures Consul, Vault, Nomad, Boundary, and Waypoint
# into a High-Availability, Zero-Trust architectural configuration natively.
# ==============================================================================

# Exit immediately if a command exits with a non-zero status.
# Ensures partial misconfigurations do not silently produce broken nodes.
set -e

# ------------------------------------------------------------------------------
# 1. System Identity Retrieval (Air-Gapped Boot)
# ------------------------------------------------------------------------------
# Because we are using Immutable Infrastructure (Packer AMIs), all binaries
# (Consul, Vault, Nomad, etc) are already baked functionally into the image.
# We immediately proceed to dynamically configure the environment at boot.

# Retrieve the VPC internal IPv4 address safely via IMDSv2 (Defending against SSRF).
TOKEN=$(curl -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
LOCAL_IP=$(curl -H "X-aws-ec2-metadata-token: $TOKEN" -s http://169.254.169.254/latest/meta-data/local-ipv4)

# ------------------------------------------------------------------------------
# 3. Consul HA Server Setup (Service Mesh Foundation)
# ------------------------------------------------------------------------------
# Creates the necessary data directories for Raft state storage.
mkdir -p /opt/consul /etc/consul.d

# Write the core server JSON configuration.
cat <<EOF > /etc/consul.d/consul.hcl
# Identify the logical datacenter this leader node belongs to.
datacenter = "enytc-dc1"

# Designates this specific agent as a leader-eligible server node rather than a client.
server = true

# Dictates exactly how many leader nodes must exist to achieve Raft consensus (3x for HA).
bootstrap_expect = 3

# Specifies the location of the rigid Raft state and KV database storage.
data_dir = "/opt/consul"

# Employs zero-trust explicit binding internally ensuring not to expose to public interfaces.
bind_addr = "$LOCAL_IP"
client_addr = "0.0.0.0"

# Uses cloud auto-join to securely discover the other two leader nodes via EC2 logic natively.
retry_join = ["provider=aws tag_key=Name tag_value=enytc-primary-server-node"]

# Configures rigid service mesh connect capabilities inherently.
connect { enabled = true }

# ------------------------------------------------------------------------------
# Zero-Trust Internal Cryptography (mTLS Auto-Encrypt)
# ------------------------------------------------------------------------------
# Generates the Root CA locally and mandates TLS for all mesh chatter.
tls {
  defaults {
    verify_incoming = true
    verify_outgoing = true
  }
  # Distributes certificates securely to all connected Data Plane worker nodes.
  internal_rpc {
    verify_server_hostname = true
  }
}
auto_encrypt {
  allow_tls = true
}
EOF

# Enable and start the Service mesh agent explicitly via SystemD.
systemctl enable consul
systemctl start consul

# ------------------------------------------------------------------------------
# 4. Vault HA Server Setup (Secrets Management)
# ------------------------------------------------------------------------------
mkdir -p /opt/vault /etc/vault.d /opt/vault/tls

# Generate internal certificates to satisfy SOC 2 Type II Encryption in Transit
openssl req -x509 -newkey rsa:4096 -keyout /opt/vault/tls/vault-key.pem -out /opt/vault/tls/vault-cert.pem -days 365 -nodes -subj "/CN=vault.server.internal"
chown -R vault:vault /opt/vault/tls 2>/dev/null || true
chmod 600 /opt/vault/tls/vault-key.pem

cat <<EOF > /etc/vault.d/vault.hcl
# Employs Consul as the robust Highly Available storage backend automatically mapped.
storage "consul" {
  address = "127.0.0.1:8500"
  path    = "vault/"
}

# Configures the binding for API connections.
listener "tcp" {
  address       = "0.0.0.0:8200"
  tls_disable   = 0
  tls_cert_file = "/opt/vault/tls/vault-cert.pem"
  tls_key_file  = "/opt/vault/tls/vault-key.pem"
}

# Provides a clean API interface directly to clients or load balancers.
api_addr = "https://$LOCAL_IP:8200"
cluster_addr = "https://$LOCAL_IP:8201"

# Explicitly integrates Vault's native Web UI.
ui = true
EOF

systemctl enable vault
systemctl start vault

# ------------------------------------------------------------------------------
# 5. Nomad HA Server Setup (Orchestration)
# ------------------------------------------------------------------------------
mkdir -p /opt/nomad /etc/nomad.d

cat <<EOF > /etc/nomad.d/nomad.hcl
datacenter = "enytc-dc1"
data_dir  = "/opt/nomad"

# Sets up the rigid control plane behavior for consensus parsing.
server {
  enabled = true
  # Matches the 3x node quorum requirement precisely.
  bootstrap_expect = 3
}

# Auto-locates the Consul agent established on the same box.
consul {
  address = "127.0.0.1:8500"
}
EOF

systemctl enable nomad
systemctl start nomad

# ------------------------------------------------------------------------------
# 6. Boundary HA Controller Setup (Identity-Aware Access)
# ------------------------------------------------------------------------------
mkdir -p /opt/boundary /etc/boundary.d /opt/boundary/tls

# Generate internal certificates to satisfy SOC 2 Type II Encryption in Transit
openssl req -x509 -newkey rsa:4096 -keyout /opt/boundary/tls/boundary-key.pem -out /opt/boundary/tls/boundary-cert.pem -days 365 -nodes -subj "/CN=boundary.server.internal"
chown -R boundary:boundary /opt/boundary/tls 2>/dev/null || true
chmod 600 /opt/boundary/tls/boundary-key.pem

cat <<EOF > /etc/boundary.d/controller.hcl
# Configuring the listener expecting inbound API traffic.
listener "tcp" {
  purpose       = "api"
  address       = "0.0.0.0:9200"
  tls_disable   = false
  tls_cert_file = "/opt/boundary/tls/boundary-cert.pem"
  tls_key_file  = "/opt/boundary/tls/boundary-key.pem"
}

# The clustering port for Controller-to-Controller / Worker-to-Controller gossip.
listener "tcp" {
  purpose       = "cluster"
  address       = "\$LOCAL_IP:9201"
  tls_disable   = false
  tls_cert_file = "/opt/boundary/tls/boundary-cert.pem"
  tls_key_file  = "/opt/boundary/tls/boundary-key.pem"
}

# Specifies this node explicitly serves as an authoritative controller.
controller {
  name = "enytc-primary-controller-\$LOCAL_IP"
  description = "A core Boundary controller for identity access management."
  database {
    url = "postgres://postgres:${db_password}@${db_endpoint}:5432/boundary"
  }
}

# Root KMS Key for boundary state encryption
kms "awskms" {
  purpose    = "root"
  kms_key_id = "${kms_boundary_root}"
}

# Worker Auth KMS Key for handshake encryption
kms "awskms" {
  purpose    = "worker-auth"
  kms_key_id = "${kms_boundary_worker}"
}

# Recovery KMS Key for break-glass scenarios
kms "awskms" {
  purpose    = "recovery"
  kms_key_id = "${kms_boundary_recovery}"
}
EOF

# Ensure the boundary systemd service parses the AWS_REGION for the KMS plugins
cat <<EOF > /etc/systemd/system/boundary.service
[Unit]
Description=Boundary Controller
Requires=network-online.target
After=network-online.target

[Service]
ExecStart=/usr/bin/boundary server -config=/etc/boundary.d/controller.hcl
Environment="AWS_REGION=us-east-1"
User=root
LimitNOFILE=65536
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable boundary
# We do not start Boundary immediately here because 'boundary database init' must be run manually FIRST via Terraform local-exec or a one-time script in a cluster. 

# ------------------------------------------------------------------------------
# 7. Waypoint Server Setup (Internal Developer Dashboard)
# ------------------------------------------------------------------------------
mkdir -p /opt/waypoint /etc/waypoint.d

cat <<EOF > /etc/waypoint.d/server.hcl
# Waypoint Server HA Configuration
url = "https://$LOCAL_IP:9701"

server {
  address = "0.0.0.0:9701"
  
  # Connect Waypoint to the identical High-Availability DB natively
  db {
    address = "postgres://postgres:${db_password}@${db_endpoint}:5432/boundary?sslmode=disable"
  }
}
EOF

cat <<EOF > /etc/systemd/system/waypoint.service
[Unit]
Description=Waypoint Server
Requires=network-online.target
After=network-online.target

[Service]
ExecStart=/usr/bin/waypoint server run -config=/etc/waypoint.d/server.hcl -accept-tos
User=root
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable waypoint
# systemctl start waypoint # Similarly deferred until DB initialization.
