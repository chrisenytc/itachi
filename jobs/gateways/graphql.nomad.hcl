# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - GRAPHQL GATEWAY
# ==============================================================================
# Represents the primary GraphQL edge API. Natively integrates with Consul
# for service discovery, Traefik for L7 ingress, and Vault for dynamic Database
# credentials, maintaining absolute Zero Trust with NO static passwords on disk.
# ==============================================================================

job "graphql-gateway" {
  region      = "global"
  datacenter  = "enytc-dc1"
  type        = "service"

  # Deploy across native data-plane nodes
  group "api" {
    count = 3 # High Availability

    network {
      port "http" {
        to = 8881
      }
    }

    # Maps natively to the Vault JWT auth method established in Terraform.
    vault {
      policies = ["amaterasu-base-policy"]
    }

    # Instructs the monolithic image to boot exclusively as the 'graphql' gateway
    env {
      SERVICE_TYPE         = "gateway"
      SERVICE_NAME         = "graphql"
      GATEWAY_NAME         = "graphql"
      NODE_ENV             = "production"
      PORT                 = "8881"
      # Injects native telemetry compatibility for distributed tracing
      OTEL_TRACES_EXPORTER = "otlp"
    }

    task "server" {
      driver = "containerd-driver"

      config {
        image           = "ghcr.io/enytc/amaterasu:latest"
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        ports = ["http"]
        
        auth {
          username = "enytc-deployer"
          password = "${REGISTRY_TOKEN}"
        }
      }

      # ----------------------------------------------------------------------
      # Vault Dynamic Secrets Injection (Aiven PostgreSQL)
      # ----------------------------------------------------------------------
      template {
        data = <<EOF
{{ with secret "database/creds/graphql_role" }}
DATABASE_USER="{{ .Data.username }}"
DATABASE_PASSWORD="{{ .Data.password }}"
DATABASE_URL="postgres://{{ .Data.username }}:{{ .Data.password }}@pg-enytc.aivencloud.com:28608/defaultdb?sslmode=require"
{{ end }}

{{ with secret "secret/data/amaterasu/shared" }}
REGISTRY_TOKEN="{{ .Data.data.github_pat }}"
TELEMETRY_API_KEY="{{ .Data.data.telemetry_api_key }}"
{{ end }}
EOF
        
        # Critically instructs Nomad to intercept this file and map it
        # natively into the Node.js process.env at boot. Never touches disk.
        env         = true
        destination = "secrets/app.env"
      }

      # ----------------------------------------------------------------------
      # High-Throughput Gateway Computing Resources
      # ----------------------------------------------------------------------
      # State-of-the-Art sane defaults heavily optimized for V8 JS Engine caching
      resources {
        cpu    = 2000 # 2 Cores allocation limit for massive JSON payload parsing and JWS processing
        memory = 2048 # 2 GB Memory limit mirroring industry standard high-throughput API scaling patterns
      }

      # ----------------------------------------------------------------------
      # Consul Service & Envoy Sidecar Native Connect
      # ----------------------------------------------------------------------
      service {
        name = "graphql"
        port = "http"

        # Dynamically spins up an Envoy proxy sidecar mathematically locked to the container.
        # This natively bridges the backend gRPCs into localhost endpoints (e.g., 127.0.0.1:8081).
        connect {
          sidecar_service {
            proxy {
              upstreams {
                destination_name = "grpc-auth"
                local_bind_port  = 8081
              }
              upstreams {
                destination_name = "grpc-wallet"
                local_bind_port  = 8082
              }
              upstreams {
                destination_name = "grpc-payment-rails"
                local_bind_port  = 8083
              }
            }
          }
        }

        # ONLY Gateways are explicitly permitted to be ingested by the Edge Ingress router
        tags = [
          "traefik.enable=true",
          "traefik.http.routers.graphql.rule=Host(`skynet.enytc.com`) && PathPrefix(`/wealth/graphql`)"
        ]

        check {
          type     = "http"
          path     = "/health"
          interval = "10s"
          timeout  = "2s"
        }
      }
    }
  }
}
