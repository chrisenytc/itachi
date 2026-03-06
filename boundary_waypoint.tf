# ==============================================================================
# ENYTC INFRASTRUCTURE PRODUCTION - BOUNDARY & WAYPOINT HA
# ==============================================================================
# Provisions the High-Availability state backend (Aurora PostgreSQL Serverless v2)
# and the strict cryptographic KMS keys required to run Boundary and Waypoint
# natively distributed across the control plane layer.
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. KMS Keys for Boundary Cryptography
# ------------------------------------------------------------------------------
# Boundary rigidly enforces that its Root, Worker-Auth, and Recovery keys are
# physically separated. We provision them here dynamically via AWS KMS.

resource "aws_kms_key" "boundary_root" {
  description             = "Boundary KMS Root Key - Encrypts the core database Event Logs."
  deletion_window_in_days = 7
  enable_key_rotation     = true
  tags                    = { Name = "enytc-boundary-root-key" }
}

resource "aws_kms_alias" "boundary_root_alias" {
  name          = "alias/enytc-boundary-root"
  target_key_id = aws_kms_key.boundary_root.key_id
}

resource "aws_kms_key" "boundary_worker_auth" {
  description             = "Boundary KMS Worker Auth Key - Encrypts Worker-to-Controller payload handshakes."
  deletion_window_in_days = 7
  enable_key_rotation     = true
  tags                    = { Name = "enytc-boundary-worker-auth-key" }
}

resource "aws_kms_alias" "boundary_worker_auth_alias" {
  name          = "alias/enytc-boundary-worker-auth"
  target_key_id = aws_kms_key.boundary_worker_auth.key_id
}

resource "aws_kms_key" "boundary_recovery" {
  description             = "Boundary KMS Recovery Key - Unlocks the global system in case of admin lockout."
  deletion_window_in_days = 7
  enable_key_rotation     = true
  tags                    = { Name = "enytc-boundary-recovery-key" }
}

resource "aws_kms_alias" "boundary_recovery_alias" {
  name          = "alias/enytc-boundary-recovery"
  target_key_id = aws_kms_key.boundary_recovery.key_id
}

# ------------------------------------------------------------------------------
# 2. IAM Policy Permissions
# ------------------------------------------------------------------------------
# Grants the HashiStack Control and Data plane nodes the exact permissions
# required to leverage these KMS keys for encryption/decryption natively.

data "aws_iam_policy_document" "boundary_kms_access" {
  statement {
    effect = "Allow"
    actions = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:DescribeKey",
      "kms:GenerateDataKey",
      "ec2:DescribeInstances"
    ]
    resources = [
      aws_kms_key.boundary_root.arn,
      aws_kms_key.boundary_worker_auth.arn,
      aws_kms_key.boundary_recovery.arn
    ]
  }
}

resource "aws_iam_role_policy" "hashistack_boundary_kms" {
  name   = "enytc-boundary-kms-policy"
  role   = aws_iam_role.hashistack_node.id
  policy = data.aws_iam_policy_document.boundary_kms_access.json
}

# ------------------------------------------------------------------------------
# 3. Aurora PostgreSQL Database (State Backend)
# ------------------------------------------------------------------------------

# Isolates the database strictly into the private subnets.
resource "aws_db_subnet_group" "hashistack_db" {
  name       = "enytc-hashistack-db-subnet"
  subnet_ids = module.network_primary.private_subnet_ids
  tags       = { Name = "enytc-hashistack-db-subnet-group" }
}

# Explicit ingress firewall restricting DB access solely to the Control Plane servers.
resource "aws_security_group" "hashistack_db_sg" {
  name        = "enytc-hashistack-db-sg"
  description = "Allows inbound PSQL purely from Control Plane servers"
  vpc_id      = module.network_primary.vpc_id

  ingress {
    description     = "PSQL strictly from Control Plane Servers"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.primary_servers_sg.id]
  }

  # Zero-Trust Egress: Explicitly disabled. Databases should never initiate outbound internet connections.
  # (Removed 0.0.0.0/0 egress entirely).
}

# Generates a highly entropic master password natively.
resource "random_password" "hashistack_db_root" {
  length           = 32
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

# Creates the Global wrapper coordinating multi-region RDS replication
resource "aws_rds_global_cluster" "hashistack_global_db" {
  global_cluster_identifier = "enytc-hashistack-global"
  engine                    = "aurora-postgresql"
  engine_version            = "16.4"
  database_name             = "boundary"
  storage_encrypted         = true
}

# High-Availability Aurora Serverless V2 Cluster (Primary in us-east-1)
resource "aws_rds_cluster" "hashistack_db" {
  cluster_identifier        = "enytc-hashistack-aurora-cluster-use1"
  global_cluster_identifier = aws_rds_global_cluster.hashistack_global_db.id
  engine                    = "aurora-postgresql"
  engine_version            = "16.4"
  database_name             = "boundary" # Boundary initializes here, Waypoint will use a separate logical DB

  master_username = "postgres"
  master_password = random_password.hashistack_db_root.result

  db_subnet_group_name   = aws_db_subnet_group.hashistack_db.name
  vpc_security_group_ids = [aws_security_group.hashistack_db_sg.id]

  # Enables Serverless V2 dynamic capacity scaling
  serverlessv2_scaling_configuration {
    min_capacity = 0.5
    max_capacity = 4.0
  }

  skip_final_snapshot = true # Disabling for ephemeral iteration speed
  storage_encrypted   = true
}

# The physical writer instance bound to the cluster
resource "aws_rds_cluster_instance" "hashistack_db_instance" {
  cluster_identifier = aws_rds_cluster.hashistack_db.id
  instance_class     = "db.serverless"
  engine             = aws_rds_cluster.hashistack_db.engine
  engine_version     = aws_rds_cluster.hashistack_db.engine_version
}

# ------------------------------------------------------------------------------
# 4. Secondary Aurora PostgreSQL Replica (Active-Active West Coast)
# ------------------------------------------------------------------------------
# Resolves the hyper-scale discrepancy by instantiating a physical read/write 
# replica attached natively to the Global Cluster squarely in `aws.west`.

# Isolates the secondary database strictly into the West Coast private subnets.
resource "aws_db_subnet_group" "hashistack_db_secondary" {
  provider   = aws.west
  name       = "enytc-hashistack-db-subnet-sec"
  subnet_ids = module.network_secondary.private_subnet_ids
  tags       = { Name = "enytc-hashistack-db-subnet-group-sec" }
}

# Explicit ingress firewall restricting DB access solely to the West Coast Control Plane servers.
resource "aws_security_group" "hashistack_db_sg_secondary" {
  provider    = aws.west
  name        = "enytc-hashistack-db-sg-sec"
  description = "Allows inbound PSQL purely from Secondary Control Plane servers"
  vpc_id      = module.network_secondary.vpc_id

  ingress {
    description     = "PSQL strictly from Secondary Servers"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.secondary_servers_sg.id]
  }

  # Zero-Trust Egress: Explicitly disabled. Databases should never initiate outbound internet connections.
  # (Removed 0.0.0.0/0 egress entirely).
}

# High-Availability Aurora Serverless V2 Cluster (Secondary in us-west-2)
resource "aws_rds_cluster" "hashistack_db_secondary" {
  provider                  = aws.west
  cluster_identifier        = "enytc-hashistack-aurora-cluster-usw2"
  global_cluster_identifier = aws_rds_global_cluster.hashistack_global_db.id
  engine                    = "aurora-postgresql"
  engine_version            = "16.4"

  # Crucial: Secondary global clusters inherit master credentials. Do not specify database_name or credentials here.

  db_subnet_group_name   = aws_db_subnet_group.hashistack_db_secondary.name
  vpc_security_group_ids = [aws_security_group.hashistack_db_sg_secondary.id]

  # Active-Active parity requires Serverless scaling exactly mirroring East Coast.
  serverlessv2_scaling_configuration {
    min_capacity = 0.5
    max_capacity = 4.0
  }

  skip_final_snapshot = true
  storage_encrypted   = true

  # We must wait for the absolute primary instance to materialize natively.
  depends_on = [aws_rds_cluster_instance.hashistack_db_instance]
}

# The physical writer/reader instance bound to the West Coast cluster.
resource "aws_rds_cluster_instance" "hashistack_db_instance_secondary" {
  provider           = aws.west
  cluster_identifier = aws_rds_cluster.hashistack_db_secondary.id
  instance_class     = "db.serverless"
  engine             = aws_rds_cluster.hashistack_db_secondary.engine
  engine_version     = aws_rds_cluster.hashistack_db_secondary.engine_version
}
