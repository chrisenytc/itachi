# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - TRAEFIK INGRESS CONTROLLER
# ==============================================================================
# This job deploys Traefik natively across all Data Plane nodes identically.
# It acts as the definitive edge for the private VPC, terminating SSL for
# *.enytc.network and utilizing Consul to dynamically route to distinct jobs.
# ==============================================================================

job "traefik-ingress" {
  region      = "global"
  datacenter  = "enytc-dc1"
  
  # Deploy as a system job to ensure it runs autonomously on every client node.
  type        = "system"

  # Requires network bridging to intercept external load balancer traffic natively.
  group "traefik" {
    network {
      # Binds dynamically to the host interfaces exposed to the AWS NLB.
      port "http" {
        static = 80
      }
      port "https" {
        static = 443
      }
      port "admin" {
        static = 8082
      }
    }

    # Integrates the official Docker image using the native Containerd execution driver.
    task "server" {
      driver = "docker" 

      config {
        image           = "traefik:v3.6"
        user            = "nonroot:nonroot"
        readonly_rootfs = true
        network_mode = "host"
        ports = ["admin", "http", "https"]
        
        # In a true immutable environment we use CLI args heavily over TOML files.
        args = [
          "--api.insecure=true",          # Native Dashboard access exclusively on internal port.
          "--accesslog=true",             # High visibility auditing internally.
          
          # Native HashiCorp Service Mesh Discovery.
          "--providers.consulcatalog=true",
          "--providers.consulcatalog.endpoint.address=127.0.0.1:8500",
          "--providers.consulcatalog.exposedByDefault=false",

          # Define the static entrypoints listening for external traffic.
          "--entrypoints.web.address=:80",
          "--entrypoints.websecure.address=:443",

          # Redirect raw port 80 HTTP strictly to port 443 HTTPS.
          "--entrypoints.web.http.redirections.entryPoint.to=websecure",
          "--entrypoints.web.http.redirections.entryPoint.scheme=https",

          # Configure ACME (Let's Encrypt) Automatic SSL Issue capability.
          "--certificatesresolvers.le.acme.email=admin@enytc.network",
          "--certificatesresolvers.le.acme.storage=acme.json",
          "--certificatesresolvers.le.acme.tlschallenge=true"
        ]
      }

      resources {
        cpu    = 250 # 250 MHz
        memory = 256 # 256 MB
      }

      service {
        name = "traefik-admin"
        port = "admin"
        tags = [
          "traefik.enable=true",
          "traefik.http.routers.traefik-admin.rule=Host(`traefik.enytc.network`)",
          "traefik.http.routers.traefik-admin.entrypoints=websecure",
          "traefik.http.routers.traefik-admin.tls.certresolver=le"
        ]
        
        check {
          type     = "tcp"
          port     = "admin"
          interval = "10s"
          timeout  = "2s"
        }
      }
    }
  }
}
