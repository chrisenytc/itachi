# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - PAYMENT RAILS GRPC MICROSERVICE
# ==============================================================================
# Bridge layer for stablecoin rail integrations. Completely isolated off the
# public network and constrained exclusively to internal Service Mesh routing.
# ==============================================================================

job "grpc-payment-rails-service" {
  region      = "global"
  datacenter  = "enytc-dc1"
  type        = "service"

  group "grpc" {
    count = 3

    network {
      port "grpc" {
        to = 50053
      }
    }

    # Authorizes exactly matching the strict payment_rails vault bound claim
    vault {
      policies = ["amaterasu-base-policy", "amaterasu-grpc-payment_rails-policy"]
      role     = "payment_rails_role"
    }

    env {
      SERVICE_TYPE         = "grpc"
      SERVICE_NAME         = "domains.cashflows.bridge.services.manager"
      NODE_ENV             = "production"
      PORT                 = "50053"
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

{{ with secret "secret/data/amaterasu/grpc/payment_rails" }}
STABLECOIN_RAILS_API_KEY="{{ .Data.data.api_key }}"
STABLECOIN_RAILS_WEBHOOK_SECRET="{{ .Data.data.webhook_secret }}"
{{ end }}
EOF
        
        env         = true
        destination = "secrets/app.env"
      }

      # ----------------------------------------------------------------------
      # Financial Rails Integration Computing Resources
      # ----------------------------------------------------------------------
      # Standard microservice bounds tuned for low-latency bridging capabilities
      resources {
        cpu    = 1000 # 1 Core limit guaranteeing execution integrity
        memory = 1024 # 1 GB baseline for queue management natively
      }

      service {
        name = "grpc-payment-rails"
        port = "grpc"

        # Mathematical Mesh Encryption Boundary encapsulating the Payment Rails proxy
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
