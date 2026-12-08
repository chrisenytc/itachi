# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - WEBHOOKS GATEWAY
# ==============================================================================
# Handles high-throughput inbound webhooks synchronously. Securely wired to
# Vault for strictly bounded, 1-hour database INSERT-only roles.
# ==============================================================================

job "webhooks-gateway" {
  region      = "global"
  datacenters = ["enytc-dc1", "enytc-dc2"]
  type        = "service"

  constraint {
    attribute = "${node.class}"
    value     = "app"
  }

  group "api" {
    count = 3 # High Availability

    network {
      port "http" {
        to = 8882
      }
    }

    # Matches the Vault Workload Identity Policy.
    vault {
      policies = ["izanami-webhooks"]
      role     = "webhooks-gateway"
    }

    env {
      SERVICE_TYPE         = "gateway"
      SERVICE_NAME         = "webhooks"
      GATEWAY_NAME         = "webhooks"
      NODE_ENV             = "production"
      PORT                 = "8882"
      # Injects native telemetry compatibility for distributed tracing
      OTEL_TRACES_EXPORTER = "otlp"
    }

    task "server" {
      driver = "containerd-driver"

      config {
        image           = "ghcr.io/enytc/amaterasu:latest"
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        ports           = ["http"]
      }

      # ----------------------------------------------------------------------
      # Vault Dynamic Secrets Injection
      # ----------------------------------------------------------------------
      template {
        data = <<EOF
{{ with secret "database/creds/webhooks-gateway" }}
DATABASE_USER="{{ .Data.username }}"
DATABASE_PASSWORD="{{ .Data.password }}"
{{ with nomadVar "nomad/jobs/izanami" }}
DATABASE_HOST="{{ .database_host }}"
DATABASE_URL="postgres://{{ $.Data.username }}:{{ $.Data.password }}@{{ .database_host }}:5432/app?sslmode=verify-full"
{{ end }}
{{ end }}
{{ with secret "secret/data/izanami/webhooks" }}
WEBHOOK_SIGNING_SECRET="{{ .Data.data.webhook_signing_secret }}"
{{ end }}
EOF
        
        env         = true
        destination = "secrets/app.env"
      }

      # ----------------------------------------------------------------------
      # Data-Intensive Pipeline Computing Resources
      # ----------------------------------------------------------------------
      # Webhooks are INSERT-heavy sequentially but low computational CPU overhead compared to Graph
      resources {
        cpu    = 1000 # 1 Core allocation for robust queue parsing capabilities natively
        memory = 1024 # 1 GB Memory allocation for standard node data pipelines
      }

      # ----------------------------------------------------------------------
      # Consul Service & Envoy Sidecar Native Connect
      # ----------------------------------------------------------------------
      service {
        name = "webhooks"
        port = "http"
        
        # Webhooks only receive ingress proxy traffic. We declare exactly zero
        # explicit upstreams, mathematically incapacitating outward connection capabilities.
        connect {
          sidecar_service {}
        }

        # ONLY Gateways are explicitly permitted to be ingested by the Edge Ingress router
        tags = [
          "traefik.enable=true",
          "traefik.http.routers.webhooks.rule=Host(`skynet.enytc.com`) && PathPrefix(`/wealth/webhooks`)"
        ]

        check {
          type     = "http"
          path     = "/webhooks/health"
          interval = "10s"
          timeout  = "2s"
        }
      }
    }
  }
}
