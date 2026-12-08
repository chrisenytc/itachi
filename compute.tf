# =============================================================================
# AMIs and Auto Scaling groups
# =============================================================================
# Packer builds in us-east-1. AMIs are regional, so the same id cannot launch
# in us-west-2. The copy is re-encrypted with the west EBS key. The name
# includes the source id, so a new Packer build replaces the copy and the
# launch template rolls.
#
# Servers are a fixed three. min, max, and the initial desired are 3, and
# CPU scaling is off. Clients scale. Payment nodes are a third group so the
# public edge cannot be scheduled onto the payment pool and the payment pool
# is not registered with the public target groups.
#
# User data is rendered from templates/userdata.sh.tftpl. Read that file
# before adding a value: if the value is a secret, it does not belong there.

resource "aws_ami_copy" "server" {
  provider          = aws.west
  name              = "${var.name_prefix}-server-${var.server_ami_id}"
  description       = "us-west-2 copy of the control plane AMI, encrypted with the regional CMK."
  source_ami_id     = var.server_ami_id
  source_ami_region = "us-east-1"
  encrypted         = true
  kms_key_id        = module.kms_ebs_usw2.arn
}

resource "aws_ami_copy" "client" {
  provider          = aws.west
  name              = "${var.name_prefix}-client-${var.client_ami_id}"
  description       = "us-west-2 copy of the client AMI, encrypted with the regional CMK."
  source_ami_id     = var.client_ami_id
  source_ami_region = "us-east-1"
  encrypted         = true
  kms_key_id        = module.kms_ebs_usw2.arn
}

locals {
  userdata_common = {
    name_prefix           = var.name_prefix
    boundary_cluster_addr = "boundary-cluster.${var.private_zone_name}:9201"
    boundary_api_hostname = local.boundary_api_hostname
    nomad_oidc_issuer     = local.nomad_issuer
    raft_bucket           = module.raft.id
    raft_kms_key_arn      = module.kms_data_use1.arn
    registry_secret_arn   = ""
  }
}

module "servers_primary" {
  source = "./modules/compute"

  name                      = "${var.name_prefix}-use1-servers"
  ami_id                    = var.server_ami_id
  instance_type             = var.server_instance_type
  subnet_ids                = module.network_primary.private_subnet_ids
  security_group_ids        = [module.security_primary.server_security_group_id]
  iam_instance_profile      = aws_iam_instance_profile.server["use1"].name
  kms_key_arn               = module.kms_ebs_use1.arn
  volume_size               = 100
  min_size                  = 3
  max_size                  = 3
  desired_capacity          = 3
  enable_cpu_scaling        = false
  health_check_grace_period = 900
  target_group_arns = compact([
    module.edge_primary.boundary_api_target_group_arn,
    module.edge_primary.boundary_cluster_target_group_arn,
  ])

  instance_tags = {
    ConsulAutoJoin = "${var.name_prefix}-dc1"
    Role           = "server"
    Datacenter     = "${var.name_prefix}-dc1"
  }

  user_data = templatefile("${path.module}/templates/userdata.sh.tftpl", merge(local.userdata_common, {
    datacenter                = "${var.name_prefix}-dc1"
    aws_region                = "us-east-1"
    consul_join_tag           = "${var.name_prefix}-dc1"
    bootstrap_expect          = "3"
    node_class                = "server"
    consul_secret_arn         = aws_secretsmanager_secret.consul_server.arn
    rds_secret_arn            = aws_rds_cluster.primary.master_user_secret[0].secret_arn
    vault_seal_key_arn        = module.kms_vault_use1.arn
    boundary_root_key_arn     = module.kms_boundary_root.arn
    boundary_worker_key_arn   = module.kms_boundary_worker.arn
    boundary_recovery_key_arn = module.kms_boundary_recovery.arn
    raft_prefix               = "use1"
    enable_boundary           = "true"
    enable_boundary_worker    = "false"
    entrypoint                = "server-bootstrap.sh"
  }))
}

module "servers_secondary" {
  source = "./modules/compute"
  providers = {
    aws = aws.west
  }

  name                      = "${var.name_prefix}-usw2-servers"
  ami_id                    = aws_ami_copy.server.id
  instance_type             = var.server_instance_type
  subnet_ids                = module.network_secondary.private_subnet_ids
  security_group_ids        = [module.security_secondary.server_security_group_id]
  iam_instance_profile      = aws_iam_instance_profile.server["usw2"].name
  kms_key_arn               = module.kms_ebs_usw2.arn
  volume_size               = 100
  min_size                  = 3
  max_size                  = 3
  desired_capacity          = 3
  enable_cpu_scaling        = false
  health_check_grace_period = 900
  target_group_arns         = []

  instance_tags = {
    ConsulAutoJoin = "${var.name_prefix}-dc2"
    Role           = "server"
    Datacenter     = "${var.name_prefix}-dc2"
  }

  user_data = templatefile("${path.module}/templates/userdata.sh.tftpl", merge(local.userdata_common, {
    datacenter                = "${var.name_prefix}-dc2"
    aws_region                = "us-west-2"
    consul_join_tag           = "${var.name_prefix}-dc2"
    bootstrap_expect          = "3"
    node_class                = "server"
    consul_secret_arn         = local.consul_server_secret_west
    rds_secret_arn            = ""
    vault_seal_key_arn        = module.kms_vault_usw2.arn
    boundary_root_key_arn     = ""
    boundary_worker_key_arn   = ""
    boundary_recovery_key_arn = ""
    raft_prefix               = "usw2"
    enable_boundary           = "false"
    enable_boundary_worker    = "false"
    entrypoint                = "server-bootstrap.sh"
  }))
}

module "app_primary" {
  source = "./modules/compute"

  name                      = "${var.name_prefix}-use1-app"
  ami_id                    = var.client_ami_id
  instance_type             = var.app_instance_type
  subnet_ids                = module.network_primary.private_subnet_ids
  security_group_ids        = [module.security_primary.app_security_group_id]
  iam_instance_profile      = aws_iam_instance_profile.app["use1"].name
  kms_key_arn               = module.kms_ebs_use1.arn
  volume_size               = 50
  min_size                  = var.app_min_size
  max_size                  = var.app_max_size
  desired_capacity          = var.app_min_size
  enable_cpu_scaling        = true
  cpu_target                = 60
  health_check_grace_period = 300
  target_group_arns = [
    module.edge_primary.app_target_group_arn,
    module.edge_primary.boundary_worker_target_group_arn,
  ]

  instance_tags = {
    ConsulAutoJoin = "${var.name_prefix}-dc1"
    Role           = "app"
    Datacenter     = "${var.name_prefix}-dc1"
  }

  user_data = templatefile("${path.module}/templates/userdata.sh.tftpl", merge(local.userdata_common, {
    datacenter                = "${var.name_prefix}-dc1"
    aws_region                = "us-east-1"
    consul_join_tag           = "${var.name_prefix}-dc1"
    bootstrap_expect          = ""
    node_class                = "app"
    consul_secret_arn         = aws_secretsmanager_secret.consul_client.arn
    registry_secret_arn       = aws_secretsmanager_secret.registry.arn
    rds_secret_arn            = ""
    vault_seal_key_arn        = ""
    boundary_root_key_arn     = ""
    boundary_worker_key_arn   = module.kms_boundary_worker.arn
    boundary_recovery_key_arn = ""
    raft_prefix               = ""
    enable_boundary           = "false"
    enable_boundary_worker    = "true"
    entrypoint                = "client-bootstrap.sh"
  }))
}

module "app_secondary" {
  source = "./modules/compute"
  providers = {
    aws = aws.west
  }

  name                      = "${var.name_prefix}-usw2-app"
  ami_id                    = aws_ami_copy.client.id
  instance_type             = var.app_instance_type
  subnet_ids                = module.network_secondary.private_subnet_ids
  security_group_ids        = [module.security_secondary.app_security_group_id]
  iam_instance_profile      = aws_iam_instance_profile.app["usw2"].name
  kms_key_arn               = module.kms_ebs_usw2.arn
  volume_size               = 50
  min_size                  = var.app_min_size
  max_size                  = var.app_max_size
  desired_capacity          = var.app_min_size
  enable_cpu_scaling        = true
  cpu_target                = 60
  health_check_grace_period = 300
  target_group_arns = [
    module.edge_secondary.app_target_group_arn,
    module.edge_secondary.boundary_worker_target_group_arn,
  ]

  instance_tags = {
    ConsulAutoJoin = "${var.name_prefix}-dc2"
    Role           = "app"
    Datacenter     = "${var.name_prefix}-dc2"
  }

  user_data = templatefile("${path.module}/templates/userdata.sh.tftpl", merge(local.userdata_common, {
    datacenter                = "${var.name_prefix}-dc2"
    aws_region                = "us-west-2"
    consul_join_tag           = "${var.name_prefix}-dc2"
    bootstrap_expect          = ""
    node_class                = "app"
    consul_secret_arn         = local.consul_client_secret_west
    registry_secret_arn       = local.registry_secret_west
    rds_secret_arn            = ""
    vault_seal_key_arn        = ""
    boundary_root_key_arn     = ""
    boundary_worker_key_arn   = aws_kms_replica_key.boundary_worker.arn
    boundary_recovery_key_arn = ""
    raft_prefix               = ""
    enable_boundary           = "false"
    enable_boundary_worker    = "true"
    entrypoint                = "client-bootstrap.sh"
  }))
}

module "payment_primary" {
  source = "./modules/compute"

  name                      = "${var.name_prefix}-use1-payments"
  ami_id                    = var.client_ami_id
  instance_type             = var.payment_instance_type
  subnet_ids                = module.network_primary.private_subnet_ids
  security_group_ids        = [module.security_primary.payment_security_group_id]
  iam_instance_profile      = aws_iam_instance_profile.payment["use1"].name
  kms_key_arn               = module.kms_ebs_use1.arn
  volume_size               = 50
  min_size                  = var.payment_min_size
  max_size                  = var.payment_max_size
  desired_capacity          = var.payment_min_size
  enable_cpu_scaling        = true
  cpu_target                = 60
  health_check_grace_period = 300
  target_group_arns         = []

  instance_tags = {
    ConsulAutoJoin = "${var.name_prefix}-dc1"
    Role           = "payments"
    Datacenter     = "${var.name_prefix}-dc1"
  }

  user_data = templatefile("${path.module}/templates/userdata.sh.tftpl", merge(local.userdata_common, {
    datacenter                = "${var.name_prefix}-dc1"
    aws_region                = "us-east-1"
    consul_join_tag           = "${var.name_prefix}-dc1"
    bootstrap_expect          = ""
    node_class                = "payments"
    consul_secret_arn         = aws_secretsmanager_secret.consul_client.arn
    registry_secret_arn       = aws_secretsmanager_secret.registry.arn
    rds_secret_arn            = ""
    vault_seal_key_arn        = ""
    boundary_root_key_arn     = ""
    boundary_worker_key_arn   = ""
    boundary_recovery_key_arn = ""
    raft_prefix               = ""
    enable_boundary           = "false"
    enable_boundary_worker    = "false"
    entrypoint                = "client-bootstrap.sh"
  }))
}

module "payment_secondary" {
  source = "./modules/compute"
  providers = {
    aws = aws.west
  }

  name                      = "${var.name_prefix}-usw2-payments"
  ami_id                    = aws_ami_copy.client.id
  instance_type             = var.payment_instance_type
  subnet_ids                = module.network_secondary.private_subnet_ids
  security_group_ids        = [module.security_secondary.payment_security_group_id]
  iam_instance_profile      = aws_iam_instance_profile.payment["usw2"].name
  kms_key_arn               = module.kms_ebs_usw2.arn
  volume_size               = 50
  min_size                  = var.payment_min_size
  max_size                  = var.payment_max_size
  desired_capacity          = var.payment_min_size
  enable_cpu_scaling        = true
  cpu_target                = 60
  health_check_grace_period = 300
  target_group_arns         = []

  instance_tags = {
    ConsulAutoJoin = "${var.name_prefix}-dc2"
    Role           = "payments"
    Datacenter     = "${var.name_prefix}-dc2"
  }

  user_data = templatefile("${path.module}/templates/userdata.sh.tftpl", merge(local.userdata_common, {
    datacenter                = "${var.name_prefix}-dc2"
    aws_region                = "us-west-2"
    consul_join_tag           = "${var.name_prefix}-dc2"
    bootstrap_expect          = ""
    node_class                = "payments"
    consul_secret_arn         = local.consul_client_secret_west
    registry_secret_arn       = local.registry_secret_west
    rds_secret_arn            = ""
    vault_seal_key_arn        = ""
    boundary_root_key_arn     = ""
    boundary_worker_key_arn   = ""
    boundary_recovery_key_arn = ""
    raft_prefix               = ""
    enable_boundary           = "false"
    enable_boundary_worker    = "false"
    entrypoint                = "client-bootstrap.sh"
  }))
}
