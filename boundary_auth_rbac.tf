# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - BOUNDARY OIDC & RBAC
# ==============================================================================
# Establishes the core Identity hierarchy within HashiCorp Boundary.
# Integrates with GitHub OIDC so engineers authenticate natively using GitHub,
# and wires their identity strictly to the `Infra-Admins` role.
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. Core Scopes (Global -> Org -> Project)
# ------------------------------------------------------------------------------

resource "boundary_scope" "global" {
  global_scope = true
  description  = "The Global Foundation Scope for Enytc. Contains the Auth Methods."
  scope_id     = "global"
}

resource "boundary_scope" "org" {
  name                     = "enytc-engineering"
  description              = "The primary engineering organization scope."
  scope_id                 = boundary_scope.global.id
  auto_create_admin_role   = true
  auto_create_default_role = true
}

resource "boundary_scope" "production" {
  name                   = "production-infrastructure"
  description            = "The core project scope holding production targets."
  scope_id               = boundary_scope.org.id
  auto_create_admin_role = true
}

# ------------------------------------------------------------------------------
# 2. Authentication Method (GitHub OIDC)
# ------------------------------------------------------------------------------
# Instead of weak local passwords, we mandate GitHub OIDC. Users must actively
# authenticate against GitHub before the Boundary Worker accepts their session.

resource "boundary_auth_method_oidc" "github" {
  name                 = "GitHub Secure Auth"
  description          = "Primary Identity Provider powered by GitHub"
  scope_id             = boundary_scope.org.id
  issuer               = "https://token.actions.githubusercontent.com" # Or an enterprise proxy if explicitly configured
  client_id            = var.github_oidc_client_id
  client_secret        = var.github_oidc_client_secret
  signing_algorithms   = ["RS256"]
  api_url_prefix       = "https://boundary.enytc.network" # The external ALB/NLB facing URL
  is_primary_for_scope = true
  state                = "active-public"
  max_age              = 0
}

# ------------------------------------------------------------------------------
# 3. RBAC (Managed Groups & Roles)
# ------------------------------------------------------------------------------

# We create a dynamic group mapped to a GitHub construct (like an Org ID or Team)
# so developers are automatically granted authorization simply by being in GitHub.
resource "boundary_managed_group" "infra_admins_oidc" {
  name           = "Infrastructure Administrators"
  description    = "Dynamic Group matching GitHub OIDC claims"
  auth_method_id = boundary_auth_method_oidc.github.id
  filter         = "\"enytc/deities\" in \"/token/groups\"" # Assumes the IdP map GitHub teams to the OIDC groups claim
}

# The final, explicitly restricted Role. Instead of giving them root AWS access,
# we narrowly grant them the exact ability to establish a session to internal Targets.
resource "boundary_role" "infrastructure_administrators" {
  name        = "Infrastructure Administrators Role"
  description = "Allows traversing the Zero Trust edge to reach Nomad/Vault UIs and EC2 SSH natively."
  scope_id    = boundary_scope.production.id
  
  # Grants explicit connection permissions ONLY to the target types inside this project (UIs + SSH)
  grant_strings = ["id=*;type=target;actions=authorize-session"]
  
  principal_ids = [boundary_managed_group.infra_admins_oidc.id]
}
