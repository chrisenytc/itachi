# =============================================================================
# Instance roles
# =============================================================================
# Three roles per Region, not one shared role. The previous role was attached
# to servers and clients and granted nothing except DescribeInstances, so the
# nodes could not unseal, read a secret, or write a snapshot. A shared role
# that did have those permissions would have handed every client the Consul
# CA private key and the Boundary root key.
#
# What each role can do:
# - servers: describe instances (Consul retry-join by tag), read the server
#   secret, unseal Vault with this Region's key, write this Region's raft
#   snapshots under its own prefix, and — in us-east-1 only — read the
#   Boundary database secret and use the Boundary keys.
# - application clients: client secret, registry secret, worker-auth key.
# - payment clients: client secret and registry secret. No worker-auth key,
#   because payment nodes do not run a Boundary worker and must not be able
#   to register as one.
#
# ec2:DescribeInstances cannot be scoped to a tag in IAM. The condition keys
# for that API do not include the tag of the instances being described.
# Compensating control is the security group: the API is reached over the
# interface endpoint, and the credential cannot do anything else useful.
#
# aws:SourceAccount on the assume-role policy stops another account from
# attaching this role if a resource policy is ever added. EC2 sends that
# condition key. Do not add aws:SourceArn here; the instance ARN does not
# exist at the moment the role is assumed, and launches fail closed.

locals {
  ec2_assume_role = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account_id
        }
      }
    }]
  })

  # Replica secret ARNs share the random suffix of the primary secret.
  consul_server_secret_west = replace(aws_secretsmanager_secret.consul_server.arn, ":us-east-1:", ":us-west-2:")
  consul_client_secret_west = replace(aws_secretsmanager_secret.consul_client.arn, ":us-east-1:", ":us-west-2:")
  registry_secret_west      = replace(aws_secretsmanager_secret.registry.arn, ":us-east-1:", ":us-west-2:")

  server_iam = {
    use1 = {
      seal_key      = module.kms_vault_use1.arn
      data_key      = module.kms_data_use1.arn
      raft_key      = module.kms_data_use1.arn
      audit_key     = module.kms_audit_use1.arn
      consul_secret = aws_secretsmanager_secret.consul_server.arn
      rds_secret    = aws_rds_cluster.primary.master_user_secret[0].secret_arn
      raft_prefix   = "use1"
      boundary_keys = [
        module.kms_boundary_root.arn,
        module.kms_boundary_worker.arn,
        module.kms_boundary_recovery.arn,
      ]
      log_group_arns = [for g in aws_cloudwatch_log_group.node_use1 : "${g.arn}:*"]
    }
    usw2 = {
      seal_key = module.kms_vault_usw2.arn
      data_key = module.kms_data_usw2.arn
      # The snapshot bucket lives in us-east-1, and an SSE-KMS key must be in
      # the same Region as the bucket. West nodes encrypt with the east data
      # key and only under the usw2/ prefix. They do not get the east secret ARNs.
      raft_key       = module.kms_data_use1.arn
      audit_key      = module.kms_audit_usw2.arn
      consul_secret  = local.consul_server_secret_west
      rds_secret     = ""
      raft_prefix    = "usw2"
      boundary_keys  = []
      log_group_arns = [for g in aws_cloudwatch_log_group.node_usw2 : "${g.arn}:*"]
    }
  }

  app_iam = {
    use1 = {
      data_key        = module.kms_data_use1.arn
      audit_key       = module.kms_audit_use1.arn
      worker_key      = module.kms_boundary_worker.arn
      consul_secret   = aws_secretsmanager_secret.consul_client.arn
      registry_secret = aws_secretsmanager_secret.registry.arn
      log_group_arns  = [for g in aws_cloudwatch_log_group.node_use1 : "${g.arn}:*"]
    }
    usw2 = {
      data_key        = module.kms_data_usw2.arn
      audit_key       = module.kms_audit_usw2.arn
      worker_key      = aws_kms_replica_key.boundary_worker.arn
      consul_secret   = local.consul_client_secret_west
      registry_secret = local.registry_secret_west
      log_group_arns  = [for g in aws_cloudwatch_log_group.node_usw2 : "${g.arn}:*"]
    }
  }

  payment_iam = {
    use1 = {
      data_key        = module.kms_data_use1.arn
      audit_key       = module.kms_audit_use1.arn
      consul_secret   = aws_secretsmanager_secret.consul_client.arn
      registry_secret = aws_secretsmanager_secret.registry.arn
      log_group_arns  = [for g in aws_cloudwatch_log_group.node_use1 : "${g.arn}:*"]
    }
    usw2 = {
      data_key        = module.kms_data_usw2.arn
      audit_key       = module.kms_audit_usw2.arn
      consul_secret   = local.consul_client_secret_west
      registry_secret = local.registry_secret_west
      log_group_arns  = [for g in aws_cloudwatch_log_group.node_usw2 : "${g.arn}:*"]
    }
  }
}

resource "aws_iam_role" "server" {
  for_each           = local.server_iam
  name               = "${var.name_prefix}-server-${each.key}"
  assume_role_policy = local.ec2_assume_role
}

resource "aws_iam_role" "app" {
  for_each           = local.app_iam
  name               = "${var.name_prefix}-app-${each.key}"
  assume_role_policy = local.ec2_assume_role
}

resource "aws_iam_role" "payment" {
  for_each           = local.payment_iam
  name               = "${var.name_prefix}-payment-${each.key}"
  assume_role_policy = local.ec2_assume_role
}

resource "aws_iam_instance_profile" "server" {
  for_each = aws_iam_role.server
  name     = each.value.name
  role     = each.value.name
}

resource "aws_iam_instance_profile" "app" {
  for_each = aws_iam_role.app
  name     = each.value.name
  role     = each.value.name
}

resource "aws_iam_instance_profile" "payment" {
  for_each = aws_iam_role.payment
  name     = each.value.name
  role     = each.value.name
}

resource "aws_iam_role_policy_attachment" "server_ssm" {
  for_each   = aws_iam_role.server
  role       = each.value.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "app_ssm" {
  for_each   = aws_iam_role.app
  role       = each.value.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "payment_ssm" {
  for_each   = aws_iam_role.payment
  role       = each.value.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "server" {
  for_each = local.server_iam
  name     = "server"
  role     = aws_iam_role.server[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid      = "DescribeForRetryJoin"
          Effect   = "Allow"
          Action   = ["ec2:DescribeInstances", "ec2:DescribeTags"]
          Resource = "*"
        },
        {
          Sid    = "ReadServerSecret"
          Effect = "Allow"
          Action = [
            "secretsmanager:GetSecretValue",
            "secretsmanager:DescribeSecret",
          ]
          Resource = compact([each.value.consul_secret, each.value.rds_secret])
        },
        {
          Sid    = "UseRegionalKeys"
          Effect = "Allow"
          Action = [
            "kms:Decrypt",
            "kms:DescribeKey",
            "kms:GenerateDataKey",
          ]
          Resource = concat(
            [each.value.seal_key, each.value.data_key, each.value.raft_key, each.value.audit_key],
            each.value.boundary_keys,
          )
        },
        {
          Sid      = "ListOwnSnapshots"
          Effect   = "Allow"
          Action   = ["s3:ListBucket"]
          Resource = module.raft.arn
          Condition = {
            StringLike = {
              "s3:prefix" = ["${each.value.raft_prefix}/*"]
            }
          }
        },
        {
          Sid      = "WriteOwnSnapshots"
          Effect   = "Allow"
          Action   = ["s3:PutObject"]
          Resource = "${module.raft.arn}/${each.value.raft_prefix}/*"
          Condition = {
            StringEquals = {
              "s3:x-amz-server-side-encryption"                = "aws:kms"
              "s3:x-amz-server-side-encryption-aws-kms-key-id" = each.value.raft_key
            }
          }
        },
        {
          # GetObject and abort do not send the encryption header, so they
          # cannot share the PutObject condition. The resource is still this
          # Region's prefix.
          Sid    = "ReadOwnSnapshots"
          Effect = "Allow"
          Action = [
            "s3:GetObject",
            "s3:AbortMultipartUpload",
          ]
          Resource = "${module.raft.arn}/${each.value.raft_prefix}/*"
        },
        {
          Sid    = "WriteNodeLogs"
          Effect = "Allow"
          Action = [
            "logs:CreateLogStream",
            "logs:PutLogEvents",
            "logs:DescribeLogStreams",
          ]
          Resource = each.value.log_group_arns
        },
      ],
    )
  })
}

resource "aws_iam_role_policy" "app" {
  for_each = local.app_iam
  name     = "app"
  role     = aws_iam_role.app[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "DescribeForRetryJoin"
        Effect   = "Allow"
        Action   = ["ec2:DescribeInstances", "ec2:DescribeTags"]
        Resource = "*"
      },
      {
        Sid    = "ReadClientSecrets"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret",
        ]
        Resource = [each.value.consul_secret, each.value.registry_secret]
      },
      {
        Sid    = "DecryptClientSecretsAndWorkerKey"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:DescribeKey",
          "kms:GenerateDataKey",
        ]
        Resource = [each.value.data_key, each.value.audit_key, each.value.worker_key]
      },
      {
        Sid    = "WriteNodeLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogStreams",
        ]
        Resource = each.value.log_group_arns
      },
    ]
  })
}

resource "aws_iam_role_policy" "payment" {
  for_each = local.payment_iam
  name     = "payment"
  role     = aws_iam_role.payment[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "DescribeForRetryJoin"
        Effect   = "Allow"
        Action   = ["ec2:DescribeInstances", "ec2:DescribeTags"]
        Resource = "*"
      },
      {
        Sid    = "ReadClientSecrets"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret",
        ]
        Resource = [each.value.consul_secret, each.value.registry_secret]
      },
      {
        # No worker-auth key. A payment node must not be able to authenticate
        # to Boundary as a worker.
        Sid    = "DecryptClientSecrets"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:DescribeKey",
        ]
        Resource = [each.value.data_key, each.value.audit_key]
      },
      {
        Sid    = "WriteNodeLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogStreams",
        ]
        Resource = each.value.log_group_arns
      },
    ]
  })
}
