# ==============================================================================
# ITACHI INFRASTRUCTURE PRODUCTION - AUTH GRPC MICROSERVICE
# ==============================================================================
# Isolated gRPC service responsible for cryptographic token generation and
# verification. The ONLY job in the cluster granted access to the JWS keys.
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

job "grpc-auth-service" {
  region      = "global"
  datacenters = ["${var.name_prefix}-dc1", "${var.name_prefix}-dc2"]
  type        = "service"

  constraint {
    attribute = "${node.class}"
    value     = "app"
  }

  group "grpc" {
    count = 3 # High Availability

    network {
      port "grpc" {
        to = 50051
      }
    }

    # Natively binds to the exact cryptographically enforced role mapping to this job
    vault {
      policies = ["${var.name_prefix}-grpc-auth"]
      role     = "grpc-auth-service"
    }

    # Job-level variables allow distinct implementations from a monolithic image
    env {
      SERVICE_TYPE         = "grpc"
      SERVICE_NAME         = "domains.auth.services.authorizer"
      NODE_ENV             = "production"
      PORT                 = "50051"
      # Injects native telemetry compatibility for distributed tracing
      OTEL_TRACES_EXPORTER = "otlp"
    }

    task "server" {
      driver = "containerd-driver"

      # Uses Vault to fetch the GitHub PAT to pull from the private registry
      config {
        image           = var.image
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        ports           = ["grpc"]
      }

      # ----------------------------------------------------------------------
      # Vault Secret Injection (JWS Keys + Shared)
      # ----------------------------------------------------------------------
      template {
        data = <<EOF
{{ with secret "secret/data/${var.name_prefix}/grpc/auth" }}
JWS_PRIVATE_KEY="{{ .Data.data.jws_private_key }}"
JWS_PUBLIC_KEY="{{ .Data.data.jws_public_key }}"
{{ end }}
EOF
        
        env         = true
        destination = "secrets/app.env"
      }

      # ----------------------------------------------------------------------
      # Cryptographic Authorization Computing Resources
      # ----------------------------------------------------------------------
      # High CPU bound task due to continuous JWS signing and verification math.
      resources {
        cpu    = 1500 # 1.5 Cores for cryptographic mathematical processing
        memory = 1536 # 1.5 GB RAM scaling for concurrent verification queues
      }

      # ----------------------------------------------------------------------
      # Consul Service Discovery & Envoy Sidecar Connect
      # ----------------------------------------------------------------------
      service {
        name = "grpc-auth"
        port = "grpc"

        # Dynamically spins up the Envoy Sidecar Proxy to natively bridge Service Mesh
        connect {
          sidecar_service {}
        }

        check {
          type     = "grpc"
          port     = "grpc"
          interval = "10s"
          timeout  = "2s"
        }
      }
    }
  }
}
