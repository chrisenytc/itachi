# ==============================================================================
# ITACHI INFRASTRUCTURE PRODUCTION - GRAPHQL GATEWAY
# ==============================================================================
# Represents the primary GraphQL edge API. Natively integrates with Consul
# for service discovery, Traefik for L7 ingress, and Vault for dynamic Database
# credentials, maintaining absolute Zero Trust with NO static passwords on disk.
# ==============================================================================

variable "name_prefix" {
  type        = string
  default     = "itachi"
  description = "Must match the platform name_prefix. Datacenters are <prefix>-dc1 and <prefix>-dc2."
}

variable "image" {
  type        = string
  default     = "ghcr.io/chrisenytc/amaterasu:latest"
  description = "Container image. Pull credentials are written into containerd at boot from the registry secret. This block does not expand a token."
}

variable "public_hostname" {
  type        = string
  default     = "skynet.example.com"
  description = "Host the proxy presents. It must be a name on the ACM certificate attached to the load balancer."
}

job "graphql-gateway" {
  region      = "global"
  datacenters = ["${var.name_prefix}-dc1", "${var.name_prefix}-dc2"]
  type        = "service"

  constraint {
    attribute = "${node.class}"
    value     = "app"
  }

  # Deploy across native data-plane nodes
  group "api" {
    count = 3 # High Availability

    network {
      port "http" {
        to = 8881
      }
    }

    # Maps natively to the Vault JWT auth method established in Terraform.
    # One policy, named for this job. There is no shared base policy: the old
    # one granted every job both database roles and a GitHub token.
    vault {
      policies = ["${var.name_prefix}-graphql"]
      role     = "graphql-gateway"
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
        # Pull auth is containerd's config on the node, from the <name_prefix>/registry secret.
        # ${REGISTRY_TOKEN} is not expanded in this block.
        image           = var.image
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        ports           = ["http"]
      }

      # ----------------------------------------------------------------------
      # Vault Dynamic Secrets Injection (Aiven PostgreSQL)
      # ----------------------------------------------------------------------
      template {
        data = <<EOF
{{ with secret "database/creds/graphql-gateway" }}
DATABASE_USER="{{ .Data.username }}"
DATABASE_PASSWORD="{{ .Data.password }}"
{{ with nomadVar "nomad/jobs/${var.name_prefix}" }}
DATABASE_HOST="{{ .database_host }}"
DATABASE_URL="postgres://{{ $.Data.username }}:{{ $.Data.password }}@{{ .database_host }}:5432/app?sslmode=verify-full"
{{ end }}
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
          "traefik.http.routers.graphql.rule=Host(`${var.public_hostname}`) && PathPrefix(`/wealth/graphql`)"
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
