# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - WALLET GRPC MICROSERVICE
# ==============================================================================
# Centralizes all interactions with the Magic Wallet-as-a-Service APIs.
# Vault enforces that ONLY this container can see the Wallet API recovery seeds.
# ==============================================================================

job "grpc-wallet-service" {
  region      = "global"
  datacenter  = "enytc-dc1"
  type        = "service"

  group "grpc" {
    count = 3

    network {
      port "grpc" {
        to = 50052
      }
    }

    # Cryptographically asserts native Vault token identity exclusively to this job
    vault {
      policies = ["amaterasu-base-policy", "amaterasu-grpc-wallet-policy"]
      role     = "wallet_role"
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
        image           = "ghcr.io/enytc/amaterasu:latest"
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        ports = ["grpc"]
        
        # Injects the GitHub PAT directly at the daemon level purely in memory.
        auth {
          username = "enytc-deployer"
          password = "${REGISTRY_TOKEN}"
        }
      }

      template {
        data = <<EOF
{{ with secret "secret/data/amaterasu/shared" }}
REGISTRY_TOKEN="{{ .Data.data.github_pat }}"
TELEMETRY_API_KEY="{{ .Data.data.telemetry_api_key }}"
{{ end }}

{{ with secret "secret/data/amaterasu/grpc/wallet" }}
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
