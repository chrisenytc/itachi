# ==============================================================================
# ITACHI INFRASTRUCTURE PRODUCTION - PAYMENT RAILS GRPC MICROSERVICE
# ==============================================================================
# Bridge layer for stablecoin rail integrations. Completely isolated off the
# public network and constrained exclusively to internal Service Mesh routing.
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

job "grpc-payment-rails-service" {
  region      = "global"
  datacenters = ["${var.name_prefix}-dc1", "${var.name_prefix}-dc2"]
  type        = "service"

  # Not the public edge. This job is the reason the payment pool exists.
  constraint {
    attribute = "${node.class}"
    value     = "payments"
  }

  group "grpc" {
    count = 3

    network {
      port "grpc" {
        to = 50053
      }
    }

    # Authorizes exactly matching the strict payment_rails vault bound claim
    vault {
      policies = ["${var.name_prefix}-grpc-payment-rails"]
      role     = "grpc-payment-rails-service"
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
        image           = var.image
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        ports = ["grpc"]
      }

      template {
        data = <<EOF
{{ with secret "secret/data/${var.name_prefix}/grpc/payment-rails" }}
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
