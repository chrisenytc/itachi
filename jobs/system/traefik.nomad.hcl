# Traefik is the application edge on app nodes only.
#
# The load balancer terminates TLS and forwards HTTP to port 8080. This task
# does not request certificates and does not expose the dashboard. Port 8082
# is the health check the target group uses (/ping). Payment nodes do not run
# this job: the constraint is the Nomad node class set by client-bootstrap.
#
# Consul's HTTP API is disabled on the nodes. The catalog provider uses HTTPS
# and the CA mounted from the host volume. Image pull credentials live in
# containerd on the node, written at boot from Secrets Manager, because the
# driver config is not a template and cannot expand a secret at pull time.

variable "name_prefix" {
  type        = string
  default     = "itachi"
  description = "Must match the platform name_prefix. Datacenters are <prefix>-dc1 and <prefix>-dc2."
}

job "traefik" {
  datacenters = ["${var.name_prefix}-dc1", "${var.name_prefix}-dc2"]
  type        = "system"

  constraint {
    attribute = "${node.class}"
    value     = "app"
  }

  group "traefik" {
    network {
      mode = "host"

      port "web" {
        static = 8080
      }

      port "ping" {
        static = 8082
      }
    }

    volume "consul-ca" {
      type      = "host"
      source    = "consul-ca"
      read_only = true
    }

    task "server" {
      driver = "containerd-driver"

      volume_mount {
        volume      = "consul-ca"
        destination = "/consul-ca"
        read_only   = true
      }

      config {
        image        = "traefik:v3.6"
        network_mode = "host"

        args = [
          "--ping=true",
          "--ping.entrypoint=ping",
          "--api.dashboard=false",
          "--api.insecure=false",
          "--accesslog=true",
          "--providers.consulcatalog=true",
          "--providers.consulcatalog.endpoint.address=127.0.0.1:8501",
          "--providers.consulcatalog.endpoint.scheme=https",
          "--providers.consulcatalog.endpoint.tls.ca=/consul-ca/ca.pem",
          "--providers.consulcatalog.exposedByDefault=false",
          "--entrypoints.web.address=:8080",
          "--entrypoints.ping.address=:8082",
        ]
      }

      resources {
        cpu    = 250
        memory = 256
      }

      service {
        name = "traefik"
        port = "web"

        check {
          type     = "http"
          path     = "/ping"
          port     = "ping"
          interval = "10s"
          timeout  = "2s"
        }
      }
    }
  }
}
