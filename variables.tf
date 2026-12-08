# =============================================================================
# Platform inputs
# =============================================================================
# Secrets that used to live here (the GitHub OIDC client secret, the database
# password) are gone. The password is created by RDS in Secrets Manager and
# never enters this state. OIDC material belongs to the control-plane stack,
# which is applied after the cluster exists.
#
# AMI ids are regional. Pass the ids Packer produced in us-east-1. This stack
# copies them into us-west-2 and re-encrypts the copy. Do not pass a west
# AMI id as server_ami_id.

variable "owner" {
  type        = string
  description = "Team accountable for this stack. Stored as a tag."
  default     = "platform"
}

variable "server_ami_id" {
  type        = string
  description = "us-east-1 AMI for control plane nodes."

  validation {
    condition     = can(regex("^ami-", var.server_ami_id))
    error_message = "server_ami_id must be an AMI id from us-east-1."
  }
}

variable "client_ami_id" {
  type        = string
  description = "us-east-1 AMI for client nodes. Application and payment pools share it; the bootstrap flag selects the role."

  validation {
    condition     = can(regex("^ami-", var.client_ami_id))
    error_message = "client_ami_id must be an AMI id from us-east-1."
  }
}

variable "server_instance_type" {
  type        = string
  description = "Control plane size. m7g.large is the floor: Vault, Consul, Nomad, and Boundary do not fit on a burstable t4g.small."
  default     = "m7g.large"
}

variable "app_instance_type" {
  type        = string
  description = "Application client size."
  default     = "m7g.xlarge"
}

variable "payment_instance_type" {
  type        = string
  description = "Payment client size. Kept separate so a resize of the public edge does not resize the payment pool."
  default     = "m7g.xlarge"
}

variable "app_min_size" {
  type        = number
  description = "Minimum application clients in each Region. Three places one in each Availability Zone."
  default     = 3
}

variable "app_max_size" {
  type        = number
  description = "Maximum application clients in each Region."
  default     = 12
}

variable "payment_min_size" {
  type        = number
  description = "Minimum payment clients in each Region. Set this to 0 only if payment-rails is not in PCI scope and you accept collapsing it onto the application pool."
  default     = 3
}

variable "payment_max_size" {
  type        = number
  description = "Maximum payment clients in each Region."
  default     = 12
}

variable "primary_azs" {
  type        = list(string)
  description = "Three us-east-1 Availability Zones."
  default     = ["us-east-1a", "us-east-1b", "us-east-1c"]

  validation {
    condition     = length(var.primary_azs) == 3
    error_message = "The control plane needs three Availability Zones."
  }
}

variable "secondary_azs" {
  type        = list(string)
  description = "Three us-west-2 Availability Zones."
  default     = ["us-west-2a", "us-west-2b", "us-west-2c"]

  validation {
    condition     = length(var.secondary_azs) == 3
    error_message = "The control plane needs three Availability Zones."
  }
}

variable "acm_certificate_arn" {
  type        = string
  description = "ACM certificate in us-east-1 for the public application load balancer. TLS is terminated here. A TCP passthrough with Let's Encrypt on the node is not used."

  validation {
    condition     = can(regex("^arn:aws:acm:us-east-1:", var.acm_certificate_arn))
    error_message = "acm_certificate_arn must be an ACM certificate in us-east-1."
  }
}

variable "acm_certificate_arn_west" {
  type        = string
  description = "ACM certificate in us-west-2. Certificates are regional; the east ARN will not attach to the west load balancer."

  validation {
    condition     = can(regex("^arn:aws:acm:us-west-2:", var.acm_certificate_arn_west))
    error_message = "acm_certificate_arn_west must be an ACM certificate in us-west-2."
  }
}

variable "edge_ingress_cidrs" {
  type        = list(string)
  description = "CIDRs allowed to open 443 on the application load balancers. Use the published ranges of the proxy in front of this platform. Empty leaves the edge closed."
  default     = []
}

variable "operator_cidrs" {
  type        = list(string)
  description = "CIDRs allowed to reach Boundary. Empty leaves operator access closed."
  default     = []
}

variable "allow_unrestricted_ingress" {
  type        = bool
  description = "Permit 0.0.0.0/0 on the edges. Leave false."
  default     = false
}

variable "boundary_api_hostname" {
  type        = string
  description = "DNS name operators and the OIDC redirect use for the Boundary API. Leave empty to use the network load balancer's own name. The control plane certificate includes this name, so changing it rolls servers."
  default     = ""
}

variable "aurora_engine_version" {
  type        = string
  description = "Aurora PostgreSQL version, identical in both Regions. Confirm it is offered before apply; AWS removes minor versions."
  default     = "16.8"
}

variable "aurora_min_capacity" {
  type        = number
  description = "Minimum Aurora Serverless v2 ACUs per Region. 0.5 is a development size and pauses useful cache. 2 is the production floor used here."
  default     = 2
}

variable "aurora_max_capacity" {
  type        = number
  description = "Maximum Aurora Serverless v2 ACUs per Region."
  default     = 16
}

variable "alarm_email" {
  type        = string
  description = "Optional address subscribed to security and health alarms. Empty skips the subscription. The topic still exists."
  default     = ""
}

variable "manage_organization" {
  type        = bool
  description = "Create the AWS Organization and attach the guardrail SCP. Leave false unless this state is applied in the management account. Applying it in a member account fails, and applying it in an account that already has an organization tries to adopt it."
  default     = false
}
