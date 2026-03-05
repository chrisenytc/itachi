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

resource "boundary_target" "secure_ssh" {
  type                     = "tcp"
  name                     = "HashiStack EC2 SSH"
  description              = "TCP Tunnel to internal EC2 instances port 22 natively via Boundary Workers"
  scope_id                 = boundary_scope.production.id
  session_connection_limit = -1
  session_max_seconds      = 3600
  
  default_port = 22
  
  # For simplicity, we bind this implicitly to the existing host set/catalog.
  # In reality, AWS EC2 plugin would dynamically discover IPs identically 
  # allowing mapping to `aws_autoscaling_group.primary_servers_asg` nodes natively.
  host_source_ids = [
    boundary_host_set_static.internal_ui_set.id 
  ]
}
