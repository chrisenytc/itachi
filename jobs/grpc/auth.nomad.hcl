# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - AUTH GRPC MICROSERVICE
# ==============================================================================
# Isolated gRPC service responsible for cryptographic token generation and
# verification. The ONLY job in the cluster granted access to the JWS keys.
# ==============================================================================

job "grpc-auth-service" {
  region      = "global"
  datacenters = ["enytc-dc1", "enytc-dc2"]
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
      policies = ["izanami-grpc-auth"]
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
        image           = "ghcr.io/enytc/amaterasu:latest"
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        ports           = ["grpc"]
      }

      # ----------------------------------------------------------------------
      # Vault Secret Injection (JWS Keys + Shared)
      # ----------------------------------------------------------------------
      template {
        data = <<EOF
{{ with secret "secret/data/izanami/grpc/auth" }}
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
