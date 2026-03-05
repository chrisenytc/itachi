# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - CONSUL SERVICE INTENTIONS
# ==============================================================================
# Mathematically enforces Zero-Trust inside the Consul Service Mesh by defaulting
# all proxy communication to DENY. Only explicit upstreams are allowed.
# ==============================================================================

# ------------------------------------------------------------------------------
# Global Mesh Default: DENY
# ------------------------------------------------------------------------------
# Any service attempting to contact any other service without explicit permission
# via an Envoy sidecar proxy is terminated immediately.
resource "consul_config_entry" "global_deny" {
  kind = "service-intentions"
  name = "*"

  config_json = jsonencode({
    Sources = [
      {
        Name   = "*"
        Action = "deny"
      }
    ]
  })
}

# ------------------------------------------------------------------------------
# Service Intentions: Auth gRPC
# ------------------------------------------------------------------------------
# Only the highly secured Edge Gateway (GraphQL) is permitted to call Auth.
resource "consul_config_entry" "auth_intentions" {
  kind = "service-intentions"
  name = "grpc-auth"

  config_json = jsonencode({
    Sources = [
      {
        Name   = "graphql"
        Action = "allow"
      }
    ]
  })
}

# ------------------------------------------------------------------------------
# Service Intentions: Wallet gRPC
# ------------------------------------------------------------------------------
# Only the GraphQL Gateway is permitted to bridge to the Wallet Service.
resource "consul_config_entry" "wallet_intentions" {
  kind = "service-intentions"
  name = "grpc-wallet"

  config_json = jsonencode({
    Sources = [
      {
        Name   = "graphql"
        Action = "allow"
      }
    ]
  })
}

# ------------------------------------------------------------------------------
# Service Intentions: Payment Rails gRPC
# ------------------------------------------------------------------------------
# Only the GraphQL Gateway is permitted to initiate Payment Rail transactions.
resource "consul_config_entry" "payment_rails_intentions" {
  kind = "service-intentions"
  name = "grpc-payment-rails"

  config_json = jsonencode({
    Sources = [
      {
        Name   = "graphql"
        Action = "allow"
      }
    ]
  })
}
