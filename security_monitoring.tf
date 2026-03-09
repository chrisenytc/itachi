# ==============================================================================
# AMATERASU INFRASTRUCTURE PRODUCTION - SECURITY MONITORING & THREAT DETECTION
# ==============================================================================
# This file provisions AWS GuardDuty to continuously monitor VPC Flow Logs,
# CloudTrail, and DNS logs for malicious activity, fulfilling SOC 2 Type II
# vulnerability management and threat detection requirements.
# ==============================================================================

resource "aws_guardduty_detector" "primary" {
  enable = true

  finding_publishing_frequency = "FIFTEEN_MINUTES"

  datasources {
    s3_logs {
      enable = true
    }
    kubernetes {
      audit_logs {
        enable = false
      }
    }
    malware_protection {
      scan_ec2_instance_with_findings {
        ebs_volumes {
          enable = true
        }
      }
    }
  }

  tags = {
    Name        = "enytc-guardduty-detector-primary"
    Environment = "production"
    Compliance  = "soc2"
  }
}

resource "aws_guardduty_detector" "secondary" {
  provider = aws.west
  enable   = true

  finding_publishing_frequency = "FIFTEEN_MINUTES"

  datasources {
    s3_logs {
      enable = true
    }
    kubernetes {
      audit_logs {
        enable = false
      }
    }
    malware_protection {
      scan_ec2_instance_with_findings {
        ebs_volumes {
          enable = true
        }
      }
    }
  }

  tags = {
    Name        = "enytc-guardduty-detector-secondary"
    Environment = "production"
    Compliance  = "soc2"
  }
}