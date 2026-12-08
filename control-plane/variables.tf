# Addresses and identity material for the second apply.
# Nothing here has a default that pretends to be a real issuer or a real URL.
# The GitHub Actions token issuer is rejected: that is a CI identity, and the
# previous stack used it as the human login for Boundary.
#
# name_prefix and nomad_issuer must be the values applied in the platform
# root. The defaults match that root. A platform apply that overrode them
# has to override them here too, or Vault will bind the wrong issuer and
# the job policies will not be the ones the Nomad jobs request.

variable "name_prefix" {
  type        = string
  description = "Platform name_prefix. Vault policy names, secret paths, and the Boundary org name are built from it."
  default     = "itachi"
}

variable "nomad_issuer" {
  type        = string
  description = "Platform nomad_issuer. Vault rejects Nomad workload tokens when this differs from the issuer the servers advertise."
  default     = "https://nomad.itachi.internal"
}

variable "vault_address" {
  type        = string
  description = "https://127.0.0.1:8200 via a Boundary tunnel, or the active node."
}

variable "nomad_jwks_ca_pem" {
  type        = string
  description = "PEM of the CA that signed the Nomad TLS certificate. Vault verifies the JWKS endpoint with it."
  sensitive   = true
}

variable "consul_address" {
  type        = string
  description = "Consul HTTPS API, for example 127.0.0.1:8501."
}

variable "consul_ca_file" {
  type        = string
  description = "Path on the machine running Terraform to the Consul CA."
}

variable "boundary_address" {
  type        = string
  description = "Boundary API address, including the scheme and port."
}

variable "boundary_auth_method_id" {
  type        = string
  description = "Password auth method id printed by boundary database init. Used once, to apply this stack."
}

variable "boundary_login_name" {
  type        = string
  description = "Login name printed by boundary database init."
}

variable "boundary_password" {
  type        = string
  description = "Password printed by boundary database init."
  sensitive   = true
}

variable "oidc_issuer" {
  type        = string
  description = "Human OIDC issuer. Not token.actions.githubusercontent.com."

  validation {
    condition     = !strcontains(var.oidc_issuer, "token.actions.githubusercontent.com")
    error_message = "token.actions.githubusercontent.com is the GitHub Actions issuer. Use the human identity provider."
  }
}

variable "oidc_client_id" {
  type        = string
  description = "OIDC client id."
}

variable "oidc_client_secret" {
  type        = string
  description = "OIDC client secret."
  sensitive   = true
}

variable "oidc_group_filter" {
  type        = string
  description = "Boundary managed-group filter for operators. Example: \"platform\" in \"/token/groups\"."
}

variable "boundary_api_url" {
  type        = string
  description = "Public https URL operators use for the OIDC callback. Must match a name on the controller certificate."
}

variable "database_operator_filter" {
  type        = string
  description = "Managed-group filter allowed to open the database target. Empty means nobody is."
  default     = ""
}

variable "database_host" {
  type        = string
  description = "Application database host. Leave null until that database exists. This stack will not invent an Aiven URL."
  default     = null
}

variable "database_username" {
  type        = string
  description = "Username Vault uses to issue application database credentials."
  default     = null
}

variable "database_password" {
  type        = string
  description = "Password for database_username."
  sensitive   = true
  default     = null
}
