# ==============================================================================
# ITACHI INFRASTRUCTURE PRODUCTION - WALLET GRPC MICROSERVICE
# ==============================================================================
# Centralizes all interactions with the Magic Wallet-as-a-Service APIs.
# Vault enforces that ONLY this container can see the Wallet API recovery seeds.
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

job "grpc-wallet-service" {
  region      = "global"
  datacenters = ["${var.name_prefix}-dc1", "${var.name_prefix}-dc2"]
  type        = "service"

  constraint {
    attribute = "${node.class}"
    value     = "app"
  }

  group "grpc" {
    count = 3

    network {
      port "grpc" {
        to = 50052
      }
    }

    # Cryptographically asserts native Vault token identity exclusively to this job
    vault {
      policies = ["${var.name_prefix}-grpc-wallet"]
      role     = "grpc-wallet-service"
    }

    # Instructs the monolithic image to boot exclusively as the 'wallet' service
    env {
      SERVICE_TYPE         = "grpc"
      SERVICE_NAME         = "domains.portfolio.wallets.services.wallet"
      NODE_ENV             = "production"
      PORT                 = "50052"
      # Injects native telemetry compatibility for distributed tracing
      OTEL_TRACES_EXPORTER = "otlp"
    }

    task "server" {
      driver = "containerd-driver"

      config {
        image           = var.image
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        ports = ["grpc"]
      }

      template {
        data = <<EOF
{{ with secret "secret/data/${var.name_prefix}/grpc/wallet" }}
MAGIC_WALLET_ACCESS_KEY="{{ .Data.data.access_key }}"
MAGIC_WALLET_RECOVERY_KEY="{{ .Data.data.recovery_key }}"
{{ end }}
EOF
        
        env         = true
        destination = "secrets/app.env"
      }

      # ----------------------------------------------------------------------
      # Wallet API Integration Computing Resources
      # ----------------------------------------------------------------------
      # Standard microservice resource bounds natively tuned for external API bridging.
      resources {
        cpu    = 1000 # 1 Core allocation for external API synchronization math
        memory = 1024 # 1 GB memory bounds for integration queuing
      }

      service {
        name = "grpc-wallet"
        port = "grpc"

        # Encapsulates this microservice strictly inside an Envoy proxy isolation mesh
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
