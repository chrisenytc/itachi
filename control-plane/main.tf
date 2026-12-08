# =============================================================================
# Vault policies, Consul intentions, Boundary grants
# =============================================================================
# Each Nomad job gets one policy and one JWT role whose bound claim is the
# job id. A shared base policy is how the previous stack handed every job the
# database roles and a GitHub token.
#
# The JWKS URL is the Nomad process on the same node as Vault. The CA is the
# operator-supplied PEM, so Vault checks the certificate instead of skipping
# verification. bound_issuer must match the oidc_issuer in the server
# bootstrap, which is var.nomad_issuer (the platform nomad_issuer).
#
# Payment tokens live 15 minutes. The others live one hour. Shorter is safer
# and more disruptive; change token_ttl in the role, not by editing the job.
#
# The database engine is created only when database_host is set. A placeholder
# hostname would make Vault hand out credentials for a database that does not
# exist, and the old creation statements granted every table.

provider "vault" {
  address = var.vault_address
}

provider "consul" {
  address = var.consul_address
  scheme  = "https"
  ca_file = var.consul_ca_file
}

provider "boundary" {
  addr                   = var.boundary_address
  auth_method_login_name = var.boundary_login_name
  auth_method_id         = var.boundary_auth_method_id
  auth_method_password   = var.boundary_password
}

resource "vault_audit" "file" {
  type = "file"
  options = {
    file_path = "/var/log/vault/audit.log"
  }
}

locals {
  jobs = {
    "graphql-gateway" = {
      policy = "${var.name_prefix}-graphql"
      ttl    = 3600
      paths = [
        "secret/data/${var.name_prefix}/graphql",
        "database/creds/graphql-gateway",
      ]
    }
    "webhooks-gateway" = {
      policy = "${var.name_prefix}-webhooks"
      ttl    = 3600
      paths = [
        "secret/data/${var.name_prefix}/webhooks",
        "database/creds/webhooks-gateway",
      ]
    }
    "grpc-auth-service" = {
      policy = "${var.name_prefix}-grpc-auth"
      ttl    = 3600
      paths  = ["secret/data/${var.name_prefix}/grpc/auth"]
    }
    "grpc-wallet-service" = {
      policy = "${var.name_prefix}-grpc-wallet"
      ttl    = 3600
      paths  = ["secret/data/${var.name_prefix}/grpc/wallet"]
    }
    "grpc-payment-rails-service" = {
      policy = "${var.name_prefix}-grpc-payment-rails"
      ttl    = 900
      paths  = ["secret/data/${var.name_prefix}/grpc/payment-rails"]
    }
  }
}

resource "vault_policy" "job" {
  for_each = local.jobs
  name     = each.value.policy

  policy = join("\n", concat(
    ["# ${each.key}. This policy is the only one the job is given."],
    [for path in each.value.paths : <<-HCL
      path "${path}" {
        capabilities = ["read"]
      }
    HCL
    ],
  ))
}

resource "vault_jwt_auth_backend" "nomad" {
  path         = "jwt-nomad"
  jwks_url     = "https://127.0.0.1:4646/.well-known/jwks.json"
  jwks_ca_pem  = var.nomad_jwks_ca_pem
  bound_issuer = var.nomad_issuer
  description  = "Nomad workload identity. The issuer is the server block oidc_issuer."
}

resource "vault_jwt_auth_backend_role" "job" {
  for_each        = local.jobs
  backend         = vault_jwt_auth_backend.nomad.path
  role_name       = each.key
  role_type       = "jwt"
  token_policies  = [vault_policy.job[each.key].name]
  token_ttl       = each.value.ttl
  token_max_ttl   = each.value.ttl
  bound_audiences = ["vault.io"]
  user_claim      = "nomad_job_id"

  bound_claims = {
    nomad_job_id    = each.key
    nomad_namespace = "default"
  }
}

resource "vault_mount" "database" {
  count = var.database_host == null ? 0 : 1
  path  = "database"
  type  = "database"

  lifecycle {
    precondition {
      condition     = var.database_username != null && var.database_password != null
      error_message = "database_host is set, so database_username and database_password are required."
    }
  }
}

resource "vault_database_secret_backend_connection" "app" {
  count         = var.database_host == null ? 0 : 1
  backend       = vault_mount.database[0].path
  name          = "app"
  allowed_roles = ["graphql-gateway", "webhooks-gateway"]

  postgresql {
    connection_url = "postgresql://{{username}}:{{password}}@${var.database_host}:5432/app?sslmode=verify-full"
    username       = var.database_username
    password       = var.database_password
  }
}

resource "vault_database_secret_backend_role" "graphql" {
  count   = var.database_host == null ? 0 : 1
  backend = vault_mount.database[0].path
  name    = "graphql-gateway"
  db_name = vault_database_secret_backend_connection.app[0].name

  creation_statements = [
    "CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}';",
    "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO \"{{name}}\";",
  ]
  revocation_statements = [
    "REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM \"{{name}}\";",
    "DROP ROLE IF EXISTS \"{{name}}\";",
  ]
  default_ttl = 3600
  max_ttl     = 3600
}

resource "vault_database_secret_backend_role" "webhooks" {
  count   = var.database_host == null ? 0 : 1
  backend = vault_mount.database[0].path
  name    = "webhooks-gateway"
  db_name = vault_database_secret_backend_connection.app[0].name

  creation_statements = [
    "CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}';",
    "GRANT INSERT ON ALL TABLES IN SCHEMA public TO \"{{name}}\";",
  ]
  revocation_statements = [
    "REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM \"{{name}}\";",
    "DROP ROLE IF EXISTS \"{{name}}\";",
  ]
  default_ttl = 3600
  max_ttl     = 3600
}

resource "consul_config_entry" "proxy_defaults" {
  kind = "proxy-defaults"
  name = "global"

  config_json = jsonencode({
    MeshGateway = { Mode = "local" }
  })
}

resource "consul_config_entry" "service_protocol" {
  for_each = {
    "graphql-gateway"    = "http"
    "webhooks-gateway"   = "http"
    "grpc-auth"          = "grpc"
    "grpc-wallet"        = "grpc"
    "grpc-payment-rails" = "grpc"
  }

  kind = "service-defaults"
  name = each.key

  config_json = jsonencode({
    Protocol = each.value
  })
}

resource "consul_config_entry" "deny" {
  kind = "service-intentions"
  name = "*"

  config_json = jsonencode({
    Sources = [{
      Name   = "*"
      Action = "deny"
    }]
  })
}

resource "consul_config_entry" "graphql_to_grpc" {
  for_each = toset(["grpc-auth", "grpc-wallet", "grpc-payment-rails"])
  kind     = "service-intentions"
  name     = each.value

  config_json = jsonencode({
    Sources = [{
      Name   = "graphql-gateway"
      Action = "allow"
    }]
  })
}

resource "boundary_scope" "org" {
  scope_id                 = "global"
  name                     = var.name_prefix
  auto_create_admin_role   = true
  auto_create_default_role = true
}

resource "boundary_scope" "project" {
  scope_id                 = boundary_scope.org.id
  name                     = var.name_prefix
  auto_create_admin_role   = true
  auto_create_default_role = true
}

resource "boundary_auth_method_oidc" "human" {
  scope_id           = boundary_scope.org.id
  name               = "human"
  description        = "Human operators. Not the CI identity provider."
  issuer             = var.oidc_issuer
  client_id          = var.oidc_client_id
  client_secret      = var.oidc_client_secret
  api_url_prefix     = var.boundary_api_url
  signing_algorithms = ["RS256"]
  allowed_audiences  = [var.oidc_client_id]
  claims_scopes      = ["openid", "profile"]
}

resource "boundary_managed_group" "operators" {
  auth_method_id = boundary_auth_method_oidc.human.id
  name           = "operators"
  filter         = var.oidc_group_filter
}

resource "boundary_host_catalog_plugin" "region" {
  for_each = toset(["us-east-1", "us-west-2"])

  scope_id    = boundary_scope.project.id
  name        = each.key
  plugin_name = "aws"

  attributes_json = jsonencode({
    region                      = each.key
    disable_credential_rotation = true
  })
}

resource "boundary_host_set_plugin" "role" {
  for_each = {
    for pair in setproduct(["us-east-1", "us-west-2"], ["server", "app", "payments"]) :
    "${pair[0]}-${pair[1]}" => { region = pair[0], role = pair[1] }
  }

  host_catalog_id = boundary_host_catalog_plugin.region[each.value.region].id
  name            = each.key
  attributes_json = jsonencode({
    filters = ["tag:Role=${each.value.role}"]
  })
}

resource "boundary_target" "ssh_servers" {
  type                     = "tcp"
  name                     = "ssh-servers"
  description              = "SSH to control plane nodes. One connection, one hour."
  scope_id                 = boundary_scope.project.id
  default_port             = 22
  session_connection_limit = 1
  session_max_seconds      = 3600
  host_source_ids = [
    boundary_host_set_plugin.role["us-east-1-server"].id,
    boundary_host_set_plugin.role["us-west-2-server"].id,
  ]
}

resource "boundary_target" "ssh_clients" {
  type                     = "tcp"
  name                     = "ssh-clients"
  description              = "SSH to application and payment nodes."
  scope_id                 = boundary_scope.project.id
  default_port             = 22
  session_connection_limit = 1
  session_max_seconds      = 3600
  host_source_ids = [
    boundary_host_set_plugin.role["us-east-1-app"].id,
    boundary_host_set_plugin.role["us-west-2-app"].id,
    boundary_host_set_plugin.role["us-east-1-payments"].id,
    boundary_host_set_plugin.role["us-west-2-payments"].id,
  ]
}

resource "boundary_target" "internal_ui" {
  type                     = "tcp"
  name                     = "internal-ui"
  description              = "Traefik on app nodes, port 8088."
  scope_id                 = boundary_scope.project.id
  default_port             = 8088
  session_connection_limit = 2
  session_max_seconds      = 3600
  host_source_ids = [
    boundary_host_set_plugin.role["us-east-1-app"].id,
    boundary_host_set_plugin.role["us-west-2-app"].id,
  ]
}

resource "boundary_target" "database" {
  type                     = "tcp"
  name                     = "boundary-database"
  description              = "Aurora writer. No principals unless database_operator_filter is set."
  scope_id                 = boundary_scope.project.id
  default_port             = 5432
  session_connection_limit = 1
  session_max_seconds      = 1800
  host_source_ids = [
    boundary_host_set_plugin.role["us-east-1-server"].id,
  ]
}

resource "boundary_role" "operators" {
  name          = "operators"
  scope_id      = boundary_scope.project.id
  principal_ids = [boundary_managed_group.operators.id]
  grant_strings = [
    "ids=${boundary_target.ssh_servers.id};type=target;actions=read,list,authorize-session",
    "ids=${boundary_target.ssh_clients.id};type=target;actions=read,list,authorize-session",
    "ids=${boundary_target.internal_ui.id};type=target;actions=read,list,authorize-session",
  ]
}

resource "boundary_managed_group" "database_operators" {
  count          = var.database_operator_filter == "" ? 0 : 1
  auth_method_id = boundary_auth_method_oidc.human.id
  name           = "database-operators"
  filter         = var.database_operator_filter
}

resource "boundary_role" "database_operators" {
  count         = var.database_operator_filter == "" ? 0 : 1
  name          = "database-operators"
  scope_id      = boundary_scope.project.id
  principal_ids = [boundary_managed_group.database_operators[0].id]
  grant_strings = [
    "ids=${boundary_target.database.id};type=target;actions=read,list,authorize-session",
  ]
}
