# =============================================================================
# Regional security groups — inputs
# =============================================================================
# One module call per Region so the east and west rule sets cannot drift the
# way the old hand-copied files did. The secondary file had previously allowed
# the primary CIDR and then sent the load balancer at the wrong CIDR, so it
# could not reach its own targets.
#
# Rules are standalone aws_vpc_security_group_*_rule resources. Do not add
# inline ingress blocks on the security groups as well. The provider fights
# itself and drops rules on the next apply.
#
# Cross-Region rules use CIDRs because a security group id is not valid in
# another Region. Those CIDRs are wide on purpose at the NACL, and narrow
# here: only Consul federation ports, and Boundary's cluster port when this
# Region runs the controllers.
#
# Payment nodes are a separate group. They can reach Vault and Consul, and
# they can receive mesh connections from the application pool. They cannot
# reach the database, they are not registered on the public load balancer,
# and they do not run Boundary ingress workers. That is the network half of
# keeping cardholder-adjacent workloads off the general node pool. Consul
# intentions are the other half and live in the control-plane stack.

variable "name_prefix" {
  type        = string
  description = "Prefix for resource names. The root module passes name_prefix."
  default     = "itachi"
}

variable "name" {
  type        = string
  description = "Short Region label, for example use1."
}

variable "vpc_id" {
  type        = string
  description = "VPC these groups belong to."
}

variable "vpc_cidr" {
  type        = string
  description = "This VPC's CIDR. Used for ICMP only. Service rules use security group references."
}

variable "peer_cidr" {
  type        = string
  description = "The other Region's VPC CIDR."
}

variable "edge_ingress_cidrs" {
  type        = list(string)
  description = "Source addresses allowed to open 443 on the application load balancer. Empty means the edge is closed."
}

variable "operator_cidrs" {
  type        = list(string)
  description = "Source addresses allowed to reach Boundary workers and, in the primary Region, the Boundary API. Empty means operators cannot connect."
}

variable "boundary_controllers" {
  type        = bool
  description = "This Region runs Boundary controllers and the Aurora writer. Only the primary Region should set this. The secondary Aurora cluster is a read replica and cannot host Boundary."
}
