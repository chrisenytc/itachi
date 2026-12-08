# Operator UI proxy. It runs on app nodes, on port 8088, so it does not take
# Traefik's port 8080. Boundary targets this port. The upstreams are HTTPS.
# Consul no longer listens on plaintext 8500, and Vault and Nomad require TLS.
# Waypoint is not part of this platform.

variable "name_prefix" {
  type        = string
  default     = "itachi"
  description = "Must match the platform name_prefix. Datacenters are <prefix>-dc1 and <prefix>-dc2."
}

job "internal-ui" {
  datacenters = ["${var.name_prefix}-dc1", "${var.name_prefix}-dc2"]
  type        = "system"

  constraint {
    attribute = "${node.class}"
    value     = "app"
  }

  group "proxy" {
    network {
      mode = "host"

      port "http" {
        static = 8088
      }
    }

    volume "consul-ca" {
      type      = "host"
      source    = "consul-ca"
      read_only = true
    }

    service {
      name = "internal-ui"
      port = "http"

      check {
        type     = "http"
        path     = "/ping"
        port     = "http"
        interval = "10s"
        timeout  = "2s"
      }
    }

    task "traefik-internal" {
      driver = "containerd-driver"

      volume_mount {
        volume      = "consul-ca"
        destination = "/consul-ca"
        read_only   = true
      }

      config {
        image = "traefik:v3.6"

        args = [
          "--api.dashboard=false",
          "--api.insecure=false",
          "--ping=true",
          "--providers.file.directory=/local/traefik",
          "--entrypoints.web.address=:8088",
          "--serversTransport.rootCAs=/consul-ca/ca.pem",
        ]
      }

      template {
        data = <<EOF
http:
  routers:
    nomad-router:
      rule: "Host(`nomad.localhost`)"
      service: "nomad-service"
    vault-router:
      rule: "Host(`vault.localhost`)"
      service: "vault-service"
    consul-router:
      rule: "Host(`consul.localhost`)"
      service: "consul-service"
    boundary-router:
      rule: "Host(`boundary.localhost`)"
      service: "boundary-service"
  services:
    nomad-service:
      loadBalancer:
        servers:
          - url: "https://nomad.service.consul:4646"
    vault-service:
      loadBalancer:
        servers:
          - url: "https://active.vault.service.consul:8200"
    consul-service:
      loadBalancer:
        servers:
          - url: "https://consul.service.consul:8501"
    boundary-service:
      loadBalancer:
        servers:
          - url: "https://boundary.service.consul:9200"
EOF
        destination = "local/traefik/dynamic_config.yml"
      }

      resources {
        cpu    = 100
        memory = 128
      }
    }
  }
}
