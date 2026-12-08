# =============================================================================
# Account guardrails
# =============================================================================
# Public access block and default EBS encryption apply to the whole account
# in each Region, not only to resources this stack creates. A bucket or
# volume created by hand later still starts closed.
#
# The password policy is for IAM users. Humans should be in IAM Identity
# Center, where MFA is enforced on the identity provider. This policy is the
# backstop for a break-glass user. It does not, and must not, be copied into
# an SCP that requires MFA on every action: that SCP rejects the CI role,
# which has no MFA device.
#
# manage_organization defaults to false. Creating an organization from a
# workload stack is how an account accidentally becomes a management account,
# or how an apply fails because one already exists. Turn it on only in the
# management account, and read the SCP before you do. The region restriction
# exempts global services. It does not deny root, and it does not deny
# s3:BypassGovernanceRetention: administrators need that for a governed
# object, and the node roles simply do not have the permission.

resource "aws_s3_account_public_access_block" "primary" {
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_account_public_access_block" "secondary" {
  provider                = aws.west
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_ebs_encryption_by_default" "primary" {
  enabled = true
}

resource "aws_ebs_encryption_by_default" "secondary" {
  provider = aws.west
  enabled  = true
}

resource "aws_iam_account_password_policy" "this" {
  minimum_password_length        = 15
  require_lowercase_characters   = true
  require_uppercase_characters   = true
  require_numbers                = true
  require_symbols                = true
  allow_users_to_change_password = true
  password_reuse_prevention      = 24
  max_password_age               = 90
  hard_expiry                    = false
}

resource "aws_organizations_organization" "this" {
  count = var.manage_organization ? 1 : 0

  feature_set = "ALL"
  enabled_policy_types = [
    "SERVICE_CONTROL_POLICY",
  ]
  aws_service_access_principals = [
    "cloudtrail.amazonaws.com",
    "config.amazonaws.com",
    "guardduty.amazonaws.com",
    "securityhub.amazonaws.com",
    "backup.amazonaws.com",
    "sso.amazonaws.com",
  ]
}

resource "aws_organizations_policy" "guardrails" {
  count = var.manage_organization ? 1 : 0

  name        = "${var.name_prefix}-guardrails"
  description = "Protect audit services and keep workloads in the two approved Regions."
  type        = "SERVICE_CONTROL_POLICY"

  content = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "DenyAuditTamper"
        Effect = "Deny"
        Action = [
          "cloudtrail:StopLogging",
          "cloudtrail:DeleteTrail",
          "cloudtrail:UpdateTrail",
          "guardduty:DeleteDetector",
          "guardduty:DisassociateFromMasterAccount",
          "securityhub:DisableSecurityHub",
          "config:StopConfigurationRecorder",
          "config:DeleteConfigurationRecorder",
          "organizations:LeaveOrganization",
        ]
        Resource = "*"
      },
      {
        Sid    = "DenyOtherRegions"
        Effect = "Deny"
        NotAction = [
          "iam:*",
          "organizations:*",
          "account:*",
          "sts:*",
          "support:*",
          "trustedadvisor:*",
          "budgets:*",
          "ce:*",
          "cur:*",
          "health:*",
          "route53:*",
          "route53domains:*",
          "cloudfront:*",
          "waf:*",
          "waf-regional:*",
          "shield:*",
          "artifact:*",
          "chatbot:*",
        ]
        Resource = "*"
        Condition = {
          StringNotEquals = {
            "aws:RequestedRegion" = ["us-east-1", "us-west-2"]
          }
          # Do not apply this to the management account's service-linked roles
          # that AWS uses during organization setup. RequestedRegion is unset
          # for some global calls; Null false means the key must be present
          # before the region check denies.
          "Null" = {
            "aws:RequestedRegion" = "false"
          }
        }
      },
    ]
  })
}

resource "aws_organizations_policy_attachment" "guardrails" {
  count = var.manage_organization ? 1 : 0

  policy_id = aws_organizations_policy.guardrails[0].id
  target_id = aws_organizations_organization.this[0].roots[0].id
}
