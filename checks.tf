# =============================================================================
# Plan-time guards
# =============================================================================
# Variable validation cannot read other variables, so the "no public internet"
# rule lives here. terraform validate does not execute preconditions; plan and
# apply do. A plan that opens 0.0.0.0/0 fails before any security group is
# changed.
#
# Empty lists are allowed and mean the edge stays closed. That is the safe
# default for a first apply, before the operator has the proxy's published
# address ranges.

resource "terraform_data" "ingress_guard" {
  lifecycle {
    precondition {
      condition = (
        var.allow_unrestricted_ingress ||
        alltrue([
          for cidr in concat(var.edge_ingress_cidrs, var.operator_cidrs) :
          cidr != "0.0.0.0/0" && cidr != "::/0"
        ])
      )
      error_message = "0.0.0.0/0 and ::/0 are refused on the application edge and on Boundary. Set allow_unrestricted_ingress only as a temporary break-glass, and turn it back off."
    }
  }
}
