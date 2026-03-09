job "internal-ui" {
  datacenters = ["enytc-dc1"]
  type        = "system" # Ensures one proxy exists natively on every data plane node

  group "proxy" {
    network {
      mode = "bridge"
      port "http" {
        # The exact port Boundary targets to establish the tunnel
        static = 8080
        to     = 8080
      }
    }

    # Registers the Traefik proxy strictly inside the internal Service Mesh
    service {
      name = "internal-ui"
      port = "http"
      tags = ["internal", "boundary-target"]

      check {
        type     = "http"
        path     = "/ping"
        interval = "10s"
        timeout  = "2s"
      }
    }

    task "traefik-internal" {
      driver = "containerd"

      config {
        image           = "traefik:v3.6"
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        args = [
          "--api.dashboard=true",
          "--ping=true",
          "--providers.file.directory=/local/traefik",
          "--providers.file.watch=true",
          "--entrypoints.web.address=:8080",
          "--log.level=INFO"
        ]
      }

      # Dynamically injects the precise routing matrix leveraging local Consul DNS.
      # By binding to `*.localhost`, when the developer opens the Boundary tunnel 
      # mapped to local-port 8080, Traefik cleanly reads the HTTP Host header identically.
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
    waypoint-router:
      rule: "Host(`waypoint.localhost`)"
      service: "waypoint-service"
    traefik-router:
      rule: "Host(`traefik.localhost`)"
      service: "api@internal"

  services:
    nomad-service:
      loadBalancer:
        servers:
          # Nomad Control Plane
          - url: "http://nomad.service.consul:4646"

    vault-service:
      loadBalancer:
        servers:
          # Vault Control Plane
          - url: "http://active.vault.service.consul:8200"

    consul-service:
      loadBalancer:
        servers:
          # Consul Control Plane
          - url: "http://consul.service.consul:8500"

    boundary-service:
      loadBalancer:
        servers:
          # Boundary Control Plane
          - url: "http://127.0.0.1:9200" # Routed via ALB originally, or explicit IPs

    waypoint-service:
      loadBalancer:
        servers:
          # Waypoint Control Plane (Requires TLS natively skip verify)
          - url: "https://127.0.0.1:9701"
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
