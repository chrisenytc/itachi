# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - BOUNDARY TARGETS
# ==============================================================================
# Defines exactly what resources exist inside the Zero Trust network that
# authorized identities are permitted to access.
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. Host Catalog & Hosts
# ------------------------------------------------------------------------------
# Defines the physical/logical locations of the backing endpoints.

resource "boundary_host_catalog_static" "internal_services" {
  name        = "Enytc Internal Services"
  description = "A catalog representing all private API and UI endpoints."
  scope_id    = boundary_scope.production.id
}

resource "boundary_host_static" "internal_ui_proxy" {
  name            = "Internal Traefik Proxy"
  description     = "The backend Nomad job serving internal UIs via *.localhost"
  host_catalog_id = boundary_host_catalog_static.internal_services.id

  # We instruct Boundary to tunnel to the exact internal LB or Consul DNS
  # executing the internal Traefik proxy on port 8080 natively.
  address = "internal-ui.service.consul"
}

resource "boundary_host_set_static" "internal_ui_set" {
  name            = "Internal UI Host Set"
  host_catalog_id = boundary_host_catalog_static.internal_services.id
  host_ids        = [boundary_host_static.internal_ui_proxy.id]
}

# ------------------------------------------------------------------------------
# 2. Secure Targets
# ------------------------------------------------------------------------------
# Targets stitch the Hosts and the allowed connection ports together, sitting
# tightly behind the RBAC perimeter.

resource "boundary_target" "internal_ui" {
  type                     = "tcp"
  name                     = "HashiStack UIs"
  description              = "Connects to Nomad, Vault, Consul, Boundary, Waypoint via Traefik"
  scope_id                 = boundary_scope.production.id
  session_connection_limit = -1
  session_max_seconds      = 3600 # Force re-auth every hour natively

  default_port = 8080

  host_source_ids = [
    boundary_host_set_static.internal_ui_set.id
  ]
}

# ------------------------------------------------------------------------------
# 3. Secure Target: Zero-Trust SSH
# ------------------------------------------------------------------------------
# Rather than hardcoding a static UI proxy, we utilize a dynamic AWS Host Catalog
# to automatically discover and map EC2 worker/server nodes natively for SSH tunneling.

resource "boundary_host_catalog_plugin" "aws_ec2" {
  name        = "AWS EC2 Discovery"
  description = "Dynamically fetches all compute instances inside the VPC"
  scope_id    = boundary_scope.production.id
  plugin_name = "aws"

  # Standard practice requires AWS credentials map to an IAM identity, often
  # deferred to the Boundary worker roles implicitly or passed as secrets.
  attributes_json = jsonencode({
    "region" = "us-east-1"
  })
}

resource "boundary_host_set_plugin" "all_ec2_nodes" {
  name            = "All HashiStack Compute Nodes"
  host_catalog_id = boundary_host_catalog_plugin.aws_ec2.id
  attributes_json = jsonencode({
    filters = [
      "tag:Name=enytc-*-node"
    ]
  })
}

resource "boundary_target" "secure_ssh" {
  type                     = "tcp"
  name                     = "HashiStack EC2 SSH"
  description              = "TCP Tunnel to internal EC2 instances port 22 natively via Boundary Workers utilizing dynamic node discovery."
  scope_id                 = boundary_scope.production.id
  session_connection_limit = -1
  session_max_seconds      = 3600

  default_port = 22

  # Binds dynamically to all discovered EC2 nodes, not just the static UI list.
  host_source_ids = [
    boundary_host_set_plugin.all_ec2_nodes.id
  ]
}

# ------------------------------------------------------------------------------
# 4. Secure Target: Aurora PostgreSQL
# ------------------------------------------------------------------------------

resource "boundary_host_static" "aurora_postgres" {
  name            = "Aurora Serverless PostgreSQL"
  description     = "The primary writer endpoint for the global HashiStack database"
  host_catalog_id = boundary_host_catalog_static.internal_services.id
  address         = aws_rds_cluster.hashistack_db.endpoint
}

resource "boundary_host_set_static" "aurora_set" {
  name            = "Aurora Database Set"
  host_catalog_id = boundary_host_catalog_static.internal_services.id
  host_ids        = [boundary_host_static.aurora_postgres.id]
}

resource "boundary_target" "aurora_postgres" {
  type                     = "tcp"
  name                     = "HashiStack Database (PSQL)"
  description              = "Secure native TCP tunnel to the private database subnet without Bastion hosts"
  scope_id                 = boundary_scope.production.id
  session_connection_limit = -1
  session_max_seconds      = 3600

  default_port = 5432

  host_source_ids = [
    boundary_host_set_static.aurora_set.id
  ]
}
