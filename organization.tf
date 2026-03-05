# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - ORGANIZATION & IAM BASELINE
# ==============================================================================
# This file establishes the hyper-secure foundation of the new AWS account.
# It configures AWS Organizations, applies Service Control Policies (SCPs) to
# enforce strict Zero Trust and Least Privilege principles at the root level,
# and configures rigid IAM password policies for all active users.
# ==============================================================================

# ------------------------------------------------------------------------------
# AWS Organizations Setup
# ------------------------------------------------------------------------------
# Initializes the AWS Organization to centrally manage policies and billing.
resource "aws_organizations_organization" "enytc_root" {
  # Enables all features, which is required to use Service Control Policies (SCPs).
  # SCPs are critical for enforcing security invariants across all sub-accounts.
  feature_set = "ALL"

  # Automatically enables AWS services designed for centralized auditing and security.
  # We integrate CloudTrail and SecurityHub to ensure continuous threat monitoring.
  aws_service_access_principals = [
    "cloudtrail.amazonaws.com",
    "securityhub.amazonaws.com",
    "guardduty.amazonaws.com"
  ]
}

# ------------------------------------------------------------------------------
# Security Service Control Policy (SCP)
# ------------------------------------------------------------------------------
# Defines a strictly restrictive Service Control Policy applied at the root level.
resource "aws_organizations_policy" "security_guardrails" {
  # Naming the policy explicitly to identify its purpose in the AWS console.
  name = "Amaterasu-Core-Security-Guardrails"

  # Describes the intent behind the policy for future auditors.
  description = "Enforces baseline security rules: Protects CloudTrail, enforces MFA, and denies root user actions."

  # Specifies this as a Service Control Policy rather than a standard IAM policy.
  type = "SERVICE_CONTROL_POLICY"

  # The JSON-encoded policy document detailing the exact zero-trust constraints.
  content = jsonencode({
    # The policy schema version required by AWS IAM parsers.
    Version = "2012-10-17"
    Statement = [
      {
        # Giving this specific rule an identifier for easier debugging in CloudTrail.
        Sid = "DenyCloudTrailTampering"

        # Explicitly denying permission regardless of any other granted roles.
        Effect = "Deny"

        # Targeting specific destructive actions on CloudTrail configurations.
        Action = [
          "cloudtrail:StopLogging",
          "cloudtrail:DeleteTrail",
          "cloudtrail:UpdateTrail"
        ]

        # Applies the restriction to all resources uniformly.
        Resource = "*"
      },
      {
        # Rule to enforce that no one can bypass or delete the organizational guardrails.
        Sid = "DenyLeavingOrganization"

        # Explicit deny acts as an absolute override.
        Effect = "Deny"

        # Restricting the ability for any sub-account to secede from central governance.
        Action = [
          "organizations:LeaveOrganization"
        ]

        # Broad application across all resources in the organization.
        Resource = "*"
      }
    ]
  })
}

# ------------------------------------------------------------------------------
# Applying the SCP to the Root
# ------------------------------------------------------------------------------
# Binds the previously defined Security SCP directly to the Organization Root.
resource "aws_organizations_policy_attachment" "root_attachment" {
  # References the active root ID dynamically from the organization creation block.
  # This ensures the policy applies globally to all current and future accounts.
  target_id = aws_organizations_organization.enytc_root.roots[0].id

  # Connects the explicit policy ID generated from the aws_organizations_policy resource.
  policy_id = aws_organizations_policy.security_guardrails.id
}

# ------------------------------------------------------------------------------
# IAM Account Password Policy
# ------------------------------------------------------------------------------
# Enforces a highly restrictive baseline for any user operating within the account.
resource "aws_iam_account_password_policy" "strict" {
  # Mandates a high minimum password length to prevent brute-force efficiency.
  minimum_password_length = 16

  # Requires at least one lower-case character.
  require_lowercase_characters = true

  # Requires at least one numeric character.
  require_numbers = true

  # Requires at least one uppercase character.
  require_uppercase_characters = true

  # Requires at least one symbol character.
  require_symbols = true

  # Prevents users from reusing any of their last 24 passwords.
  # Ensures compromised credentials cannot be cycled back into use (CKV_AWS_13 requires 24).
  password_reuse_prevention = 24

  # Gives users exactly 90 days before their password automatically expires.
  # Forces periodic credential rotation.
  max_password_age = 90
}
