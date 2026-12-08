# =============================================================================
# Operator-seeded secrets
# =============================================================================
# Terraform creates the secret containers and the replica. It does not create
# a secret version. A version written here would be stored in the state file,
# which is a worse place for a gossip key or a CA private key than Secrets
# Manager.
#
# scripts/seed-secrets.sh writes the first version after apply. Until that
# runs, nodes boot, fail to read the secret, and exit. That is the intended
# failure: a node must not start Consul with an empty gossip key or a
# generated-on-the-box CA.
#
# The CA private key is in the server secret only. Client nodes receive the
# gossip key and the CA certificate, then ask a server for a leaf certificate
# (Consul auto-encrypt). A stolen client instance profile cannot mint a
# server certificate.

resource "aws_secretsmanager_secret" "consul_server" {
  name                    = "${var.name_prefix}/consul/server"
  description             = "Consul gossip key, CA certificate, and CA private key. Server role only."
  kms_key_id              = module.kms_data_use1.arn
  recovery_window_in_days = 30

  replica {
    region     = "us-west-2"
    kms_key_id = module.kms_data_usw2.arn
  }
}

resource "aws_secretsmanager_secret" "consul_client" {
  name                    = "${var.name_prefix}/consul/client"
  description             = "Consul gossip key and CA certificate. No private key."
  kms_key_id              = module.kms_data_use1.arn
  recovery_window_in_days = 30

  replica {
    region     = "us-west-2"
    kms_key_id = module.kms_data_usw2.arn
  }
}

resource "aws_secretsmanager_secret" "registry" {
  name                    = "${var.name_prefix}/registry"
  description             = "Image registry username and password. Client roles only. Not a GitHub token for every job."
  kms_key_id              = module.kms_data_use1.arn
  recovery_window_in_days = 30

  replica {
    region     = "us-west-2"
    kms_key_id = module.kms_data_usw2.arn
  }
}
