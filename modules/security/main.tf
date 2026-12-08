# =============================================================================
# Regional security groups
# =============================================================================
# Read this before adding a port.
#
# Security groups are stateful. If A is allowed to connect to B, the reply
# is allowed without a matching egress rule on B. You still need the egress
# rule on A and the ingress rule on B. The old groups allowed ingress on
# Raft ports and then permitted egress only on 443, so a server could not
# open a connection to its peers and the quorum could not form.
#
# Egress to 0.0.0.0/0 is TCP 443 only. That is the path for AWS APIs in the
# other Region (a VPC endpoint is regional), container registries, and
# payment processors. It is not "all protocols". Replacing it with the VPC
# CIDR looks stricter and breaks the cluster, because NAT destinations are
# public addresses, not addresses inside the VPC.
#
# Port 22 is accepted only from the control plane security group. Ingress
# workers on the application pool are not allowed to open SSH. An operator
# session enters through a worker, Boundary hops to an egress worker on a
# server, and that server is the thing that dials port 22. Payment nodes
# accept SSH from servers for break-glass and from nowhere else.

terraform {
  required_version = ">= 1.17.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

locals {
  server_tcp = {
    consul-rpc       = 8300
    consul-lan       = 8301
    consul-wan       = 8302
    nomad-rpc        = 4647
    vault-api        = 8200
    vault-cluster    = 8201
    boundary-api     = 9200
    boundary-cluster = 9201
    ssh              = 22
  }

  server_udp = {
    consul-lan = 8301
    consul-wan = 8302
    nomad-serf = 4648
  }
}

resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-${var.name}-alb"
  description = "Public application edge. TLS only, from the configured caller ranges."
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name_prefix}-${var.name}-alb" }
}

resource "aws_security_group" "boundary_nlb" {
  name        = "${var.name_prefix}-${var.name}-boundary"
  description = "Operator entry to Boundary workers and, in the primary Region, the controller API."
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name_prefix}-${var.name}-boundary" }
}

resource "aws_security_group" "boundary_cluster" {
  count = var.boundary_controllers ? 1 : 0

  name        = "${var.name_prefix}-${var.name}-boundary-cluster"
  description = "Internal load balancer workers use to reach Boundary controllers."
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name_prefix}-${var.name}-boundary-cluster" }
}

resource "aws_security_group" "servers" {
  name        = "${var.name_prefix}-${var.name}-servers"
  description = "Consul, Vault, Nomad, and Boundary controllers."
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name_prefix}-${var.name}-servers" }
}

resource "aws_security_group" "app" {
  name        = "${var.name_prefix}-${var.name}-app"
  description = "Application clients, Traefik, and Boundary ingress workers."
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name_prefix}-${var.name}-app" }
}

resource "aws_security_group" "payment" {
  name        = "${var.name_prefix}-${var.name}-payment"
  description = "Payment clients. No public ports and no path to the database."
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name_prefix}-${var.name}-payment" }
}

resource "aws_security_group" "database" {
  name        = "${var.name_prefix}-${var.name}-database"
  description = "Aurora. Accepts Postgres only from the control plane in this Region."
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name_prefix}-${var.name}-database" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  for_each = toset(var.edge_ingress_cidrs)

  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from an approved edge range"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = each.value
}

# Port 80 exists only so the load balancer can redirect it to 443. There is
# no target on this port and no security group path from the load balancer
# to a node on port 80.
resource "aws_vpc_security_group_ingress_rule" "alb_http_redirect" {
  for_each = toset(var.edge_ingress_cidrs)

  security_group_id = aws_security_group.alb.id
  description       = "HTTP redirect to HTTPS"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  for_each = {
    web  = 8080
    ping = 8082
  }

  security_group_id            = aws_security_group.alb.id
  description                  = "Traefik ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = each.value
  to_port                      = each.value
  referenced_security_group_id = aws_security_group.app.id
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  for_each = {
    web  = 8080
    ping = 8082
  }

  security_group_id            = aws_security_group.app.id
  description                  = "Traefik ${each.key} from the application load balancer"
  ip_protocol                  = "tcp"
  from_port                    = each.value
  to_port                      = each.value
  referenced_security_group_id = aws_security_group.alb.id
}

resource "aws_vpc_security_group_ingress_rule" "boundary_workers" {
  for_each = toset(var.operator_cidrs)

  security_group_id = aws_security_group.boundary_nlb.id
  description       = "Boundary worker proxy from an operator range"
  ip_protocol       = "tcp"
  from_port         = 9202
  to_port           = 9202
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_ingress_rule" "boundary_api" {
  for_each = var.boundary_controllers ? toset(var.operator_cidrs) : toset([])

  security_group_id = aws_security_group.boundary_nlb.id
  description       = "Boundary controller API from an operator range"
  ip_protocol       = "tcp"
  from_port         = 9200
  to_port           = 9200
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_egress_rule" "boundary_nlb_workers" {
  security_group_id            = aws_security_group.boundary_nlb.id
  description                  = "Worker proxy to application clients"
  ip_protocol                  = "tcp"
  from_port                    = 9202
  to_port                      = 9202
  referenced_security_group_id = aws_security_group.app.id
}

resource "aws_vpc_security_group_egress_rule" "boundary_nlb_api" {
  count = var.boundary_controllers ? 1 : 0

  security_group_id            = aws_security_group.boundary_nlb.id
  description                  = "Controller API to control plane nodes"
  ip_protocol                  = "tcp"
  from_port                    = 9200
  to_port                      = 9200
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_ingress_rule" "app_worker_proxy" {
  security_group_id            = aws_security_group.app.id
  description                  = "Boundary worker proxy from its load balancer"
  ip_protocol                  = "tcp"
  from_port                    = 9202
  to_port                      = 9202
  referenced_security_group_id = aws_security_group.boundary_nlb.id
}

resource "aws_vpc_security_group_ingress_rule" "server_boundary_api" {
  count = var.boundary_controllers ? 1 : 0

  security_group_id            = aws_security_group.servers.id
  description                  = "Boundary API from the operator load balancer"
  ip_protocol                  = "tcp"
  from_port                    = 9200
  to_port                      = 9200
  referenced_security_group_id = aws_security_group.boundary_nlb.id
}

resource "aws_vpc_security_group_ingress_rule" "cluster_from_app" {
  count = var.boundary_controllers ? 1 : 0

  security_group_id            = aws_security_group.boundary_cluster[0].id
  description                  = "Workers in this Region dialing controllers"
  ip_protocol                  = "tcp"
  from_port                    = 9201
  to_port                      = 9201
  referenced_security_group_id = aws_security_group.app.id
}

resource "aws_vpc_security_group_ingress_rule" "cluster_from_peer" {
  count = var.boundary_controllers ? 1 : 0

  security_group_id = aws_security_group.boundary_cluster[0].id
  description       = "Workers in the other Region dialing controllers"
  ip_protocol       = "tcp"
  from_port         = 9201
  to_port           = 9201
  cidr_ipv4         = var.peer_cidr
}

resource "aws_vpc_security_group_egress_rule" "cluster_to_servers" {
  count = var.boundary_controllers ? 1 : 0

  security_group_id            = aws_security_group.boundary_cluster[0].id
  description                  = "Controller cluster port"
  ip_protocol                  = "tcp"
  from_port                    = 9201
  to_port                      = 9201
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_ingress_rule" "server_from_cluster_nlb" {
  count = var.boundary_controllers ? 1 : 0

  security_group_id            = aws_security_group.servers.id
  description                  = "Boundary cluster port from the internal load balancer"
  ip_protocol                  = "tcp"
  from_port                    = 9201
  to_port                      = 9201
  referenced_security_group_id = aws_security_group.boundary_cluster[0].id
}

resource "aws_vpc_security_group_ingress_rule" "server_self_tcp" {
  for_each = local.server_tcp

  security_group_id            = aws_security_group.servers.id
  description                  = "Control plane ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = each.value
  to_port                      = each.value
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_ingress_rule" "server_self_udp" {
  for_each = local.server_udp

  security_group_id            = aws_security_group.servers.id
  description                  = "Control plane ${each.key}"
  ip_protocol                  = "udp"
  from_port                    = each.value
  to_port                      = each.value
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_egress_rule" "server_self_tcp" {
  for_each = local.server_tcp

  security_group_id            = aws_security_group.servers.id
  description                  = "Control plane ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = each.value
  to_port                      = each.value
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_egress_rule" "server_self_udp" {
  for_each = local.server_udp

  security_group_id            = aws_security_group.servers.id
  description                  = "Control plane ${each.key}"
  ip_protocol                  = "udp"
  from_port                    = each.value
  to_port                      = each.value
  referenced_security_group_id = aws_security_group.servers.id
}

locals {
  client_groups = {
    app     = aws_security_group.app.id
    payment = aws_security_group.payment.id
  }

  # Clients open these toward servers. Servers must accept them.
  client_to_server_tcp = {
    consul-rpc = 8300
    consul-lan = 8301
    nomad-rpc  = 4647
    vault-api  = 8200
  }
}

resource "aws_vpc_security_group_ingress_rule" "server_from_clients_tcp" {
  for_each = {
    for pair in setproduct(keys(local.client_groups), keys(local.client_to_server_tcp)) :
    "${pair[0]}-${pair[1]}" => {
      group = local.client_groups[pair[0]]
      port  = local.client_to_server_tcp[pair[1]]
      name  = "${pair[0]} ${pair[1]}"
    }
  }

  security_group_id            = aws_security_group.servers.id
  description                  = each.value.name
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
  referenced_security_group_id = each.value.group
}

resource "aws_vpc_security_group_ingress_rule" "server_from_clients_gossip" {
  for_each = local.client_groups

  security_group_id            = aws_security_group.servers.id
  description                  = "${each.key} Consul gossip"
  ip_protocol                  = "udp"
  from_port                    = 8301
  to_port                      = 8301
  referenced_security_group_id = each.value
}

resource "aws_vpc_security_group_ingress_rule" "server_from_app_boundary" {
  security_group_id            = aws_security_group.servers.id
  description                  = "Application workers dialing the controller cluster port directly"
  ip_protocol                  = "tcp"
  from_port                    = 9201
  to_port                      = 9201
  referenced_security_group_id = aws_security_group.app.id
}

resource "aws_vpc_security_group_egress_rule" "clients_to_servers_tcp" {
  for_each = {
    for pair in setproduct(keys(local.client_groups), keys(local.client_to_server_tcp)) :
    "${pair[0]}-${pair[1]}" => {
      group = local.client_groups[pair[0]]
      port  = local.client_to_server_tcp[pair[1]]
      name  = pair[1]
    }
  }

  security_group_id            = each.value.group
  description                  = each.value.name
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_egress_rule" "clients_to_servers_gossip" {
  for_each = local.client_groups

  security_group_id            = each.value
  description                  = "Consul gossip to servers"
  ip_protocol                  = "udp"
  from_port                    = 8301
  to_port                      = 8301
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_egress_rule" "app_to_boundary_cluster" {
  security_group_id            = aws_security_group.app.id
  description                  = "Boundary cluster port on servers"
  ip_protocol                  = "tcp"
  from_port                    = 9201
  to_port                      = 9201
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_egress_rule" "app_to_peer_boundary" {
  security_group_id = aws_security_group.app.id
  description       = "Boundary controllers in the other Region"
  ip_protocol       = "tcp"
  from_port         = 9201
  to_port           = 9201
  cidr_ipv4         = var.peer_cidr
}

resource "aws_vpc_security_group_ingress_rule" "server_peer_tcp" {
  for_each = {
    consul-rpc = 8300
    consul-wan = 8302
  }

  security_group_id = aws_security_group.servers.id
  description       = "Peer Region ${each.key}"
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
  cidr_ipv4         = var.peer_cidr
}

resource "aws_vpc_security_group_ingress_rule" "server_peer_udp" {
  security_group_id = aws_security_group.servers.id
  description       = "Peer Region Consul WAN gossip"
  ip_protocol       = "udp"
  from_port         = 8302
  to_port           = 8302
  cidr_ipv4         = var.peer_cidr
}

resource "aws_vpc_security_group_ingress_rule" "server_peer_boundary" {
  count = var.boundary_controllers ? 1 : 0

  security_group_id = aws_security_group.servers.id
  description       = "Peer Region workers that bypass the internal load balancer"
  ip_protocol       = "tcp"
  from_port         = 9201
  to_port           = 9201
  cidr_ipv4         = var.peer_cidr
}

resource "aws_vpc_security_group_egress_rule" "server_peer_tcp" {
  for_each = {
    consul-rpc = 8300
    consul-wan = 8302
  }

  security_group_id = aws_security_group.servers.id
  description       = "Peer Region ${each.key}"
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
  cidr_ipv4         = var.peer_cidr
}

resource "aws_vpc_security_group_egress_rule" "server_peer_udp" {
  security_group_id = aws_security_group.servers.id
  description       = "Peer Region Consul WAN gossip"
  ip_protocol       = "udp"
  from_port         = 8302
  to_port           = 8302
  cidr_ipv4         = var.peer_cidr
}

resource "aws_vpc_security_group_ingress_rule" "gossip_between_pools_tcp" {
  for_each = {
    app-from-app         = { dest = aws_security_group.app.id, src = aws_security_group.app.id }
    app-from-payment     = { dest = aws_security_group.app.id, src = aws_security_group.payment.id }
    payment-from-payment = { dest = aws_security_group.payment.id, src = aws_security_group.payment.id }
    payment-from-app     = { dest = aws_security_group.payment.id, src = aws_security_group.app.id }
  }

  security_group_id            = each.value.dest
  description                  = "Consul LAN gossip"
  ip_protocol                  = "tcp"
  from_port                    = 8301
  to_port                      = 8301
  referenced_security_group_id = each.value.src
}

resource "aws_vpc_security_group_ingress_rule" "gossip_between_pools_udp" {
  for_each = {
    app-from-app         = { dest = aws_security_group.app.id, src = aws_security_group.app.id }
    app-from-payment     = { dest = aws_security_group.app.id, src = aws_security_group.payment.id }
    payment-from-payment = { dest = aws_security_group.payment.id, src = aws_security_group.payment.id }
    payment-from-app     = { dest = aws_security_group.payment.id, src = aws_security_group.app.id }
  }

  security_group_id            = each.value.dest
  description                  = "Consul LAN gossip"
  ip_protocol                  = "udp"
  from_port                    = 8301
  to_port                      = 8301
  referenced_security_group_id = each.value.src
}

resource "aws_vpc_security_group_egress_rule" "gossip_between_pools_tcp" {
  for_each = {
    app-to-app         = { src = aws_security_group.app.id, dest = aws_security_group.app.id }
    app-to-payment     = { src = aws_security_group.app.id, dest = aws_security_group.payment.id }
    payment-to-payment = { src = aws_security_group.payment.id, dest = aws_security_group.payment.id }
    payment-to-app     = { src = aws_security_group.payment.id, dest = aws_security_group.app.id }
  }

  security_group_id            = each.value.src
  description                  = "Consul LAN gossip"
  ip_protocol                  = "tcp"
  from_port                    = 8301
  to_port                      = 8301
  referenced_security_group_id = each.value.dest
}

resource "aws_vpc_security_group_egress_rule" "gossip_between_pools_udp" {
  for_each = {
    app-to-app         = { src = aws_security_group.app.id, dest = aws_security_group.app.id }
    app-to-payment     = { src = aws_security_group.app.id, dest = aws_security_group.payment.id }
    payment-to-payment = { src = aws_security_group.payment.id, dest = aws_security_group.payment.id }
    payment-to-app     = { src = aws_security_group.payment.id, dest = aws_security_group.app.id }
  }

  security_group_id            = each.value.src
  description                  = "Consul LAN gossip"
  ip_protocol                  = "udp"
  from_port                    = 8301
  to_port                      = 8301
  referenced_security_group_id = each.value.dest
}

resource "aws_vpc_security_group_ingress_rule" "mesh" {
  for_each = {
    app-from-app         = { dest = aws_security_group.app.id, src = aws_security_group.app.id }
    payment-from-app     = { dest = aws_security_group.payment.id, src = aws_security_group.app.id }
    payment-from-payment = { dest = aws_security_group.payment.id, src = aws_security_group.payment.id }
  }

  security_group_id            = each.value.dest
  description                  = "Consul service mesh dynamic ports"
  ip_protocol                  = "tcp"
  from_port                    = 20000
  to_port                      = 32000
  referenced_security_group_id = each.value.src
}

resource "aws_vpc_security_group_egress_rule" "mesh" {
  for_each = {
    app-to-app         = { src = aws_security_group.app.id, dest = aws_security_group.app.id }
    app-to-payment     = { src = aws_security_group.app.id, dest = aws_security_group.payment.id }
    payment-to-payment = { src = aws_security_group.payment.id, dest = aws_security_group.payment.id }
  }

  security_group_id            = each.value.src
  description                  = "Consul service mesh dynamic ports"
  ip_protocol                  = "tcp"
  from_port                    = 20000
  to_port                      = 32000
  referenced_security_group_id = each.value.dest
}

resource "aws_vpc_security_group_ingress_rule" "ssh_from_servers" {
  for_each = local.client_groups

  security_group_id            = each.value
  description                  = "SSH from control plane egress workers only"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_egress_rule" "ssh_to_clients" {
  for_each = local.client_groups

  security_group_id            = aws_security_group.servers.id
  description                  = "SSH to ${each.key} nodes"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = each.value
}

resource "aws_vpc_security_group_egress_rule" "server_nomad_to_clients" {
  for_each = local.client_groups

  security_group_id            = aws_security_group.servers.id
  description                  = "Nomad RPC to ${each.key} clients"
  ip_protocol                  = "tcp"
  from_port                    = 4647
  to_port                      = 4647
  referenced_security_group_id = each.value
}

resource "aws_vpc_security_group_ingress_rule" "clients_nomad_from_servers" {
  for_each = local.client_groups

  security_group_id            = each.value
  description                  = "Nomad RPC from servers"
  ip_protocol                  = "tcp"
  from_port                    = 4647
  to_port                      = 4647
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_egress_rule" "https_out" {
  for_each = merge(local.client_groups, { servers = aws_security_group.servers.id })

  security_group_id = each.value
  description       = "HTTPS to AWS endpoints, registries, and external APIs"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "time_sync" {
  for_each = merge(local.client_groups, { servers = aws_security_group.servers.id })

  security_group_id = each.value
  description       = "Amazon Time Sync"
  ip_protocol       = "udp"
  from_port         = 123
  to_port           = 123
  cidr_ipv4         = "169.254.169.123/32"
}

resource "aws_vpc_security_group_ingress_rule" "database" {
  security_group_id            = aws_security_group.database.id
  description                  = "Postgres from the control plane only"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.servers.id
}

resource "aws_vpc_security_group_egress_rule" "servers_to_database" {
  security_group_id            = aws_security_group.servers.id
  description                  = "Postgres to Aurora"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.database.id
}
