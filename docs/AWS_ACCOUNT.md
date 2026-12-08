# AWS account foundation

Manual work that has to exist before [the platform apply](../README.md#bring-up). Terraform in this repository assumes a workload account that already belongs to an organization, with humans coming from IAM Identity Center, a state bucket it did not create, issued certificates, and room in the Graviton quota to launch.

Do this in the commercial partition (`aws`). The providers are hardcoded to `us-east-1` and `us-west-2`. GovCloud and the China partition are a different repository.

This is the production path. A single account that is also the payer, the identity store, the audit log, and the workload is a lab. It has no SCP in front of a compromised terraform role, and the CloudTrail this stack creates can be stopped by anything in that account that can call `cloudtrail:StopLogging`. Leave `manage_organization` false either way.

## What "done" means

You can run `terraform plan` in the workload account only when all of these are true:

- The management account holds the organization, the SCPs, and IAM Identity Center. It runs no Itachi resources.
- The workload account is a member. Root has MFA, no access keys, and is not how you log in day to day.
- A permission set lets a small platform group administer the workload account, with MFA enforced at the identity provider.
- Service Quotas shows the Graviton On-Demand increase as approved in both Regions.
- The state bucket exists in `us-east-1`, versioned, encrypted with a customer-managed key, public access blocked, and its name does not start with the platform `name_prefix` followed by a hyphen (default `itachi-`).
- ACM certificates in both Regions are `ISSUED`.
- GuardDuty, Security Hub, and AWS Config are not already turned on in the workload account, unless you are prepared to import them. This stack creates those singletons.
- `edge_ingress_cidrs` is the proxy's published ranges, or empty. It is not `0.0.0.0/0`.

## 1. Accounts and email

Create four accounts when you can. Three is the floor: management, log archive, workload. The security tooling account is where GuardDuty, Security Hub, and IAM Access Analyzer are delegated for every account except the one Itachi owns (see [collisions](#7-do-not-pre-create-these-in-the-workload-account)).

| Account | Runs | Root mailbox |
| --- | --- | --- |
| Management | Organizations, SCPs, IAM Identity Center, billing, Cost Explorer | A distribution list the company owns, not a personal inbox |
| Log archive | Organization CloudTrail bucket, Config history for the org. No workloads. | Its own address. AWS requires a unique email per account. |
| Security tooling | Delegated admin for GuardDuty, Security Hub, Access Analyzer, Detective | Its own address |
| Workload (production) | This repository | Its own address |

Use plus-addressing or a group per account (`aws-root-mgmt@`, `aws-root-logs@`, `aws-root-security@`, `aws-root-prod@`) so a person leaving does not take the root mailbox with them. Store each root password in the team password manager at creation. There is no later "we will find the root password" that ends well.

Create the management account at the AWS signup page. Finish payment verification and phone verification before you open quota requests. Unverified accounts cannot raise quotas, and this stack will not launch on the default Graviton quota of a new account.

Name the account in the billing console and set an IAM account alias. Set the alternate contacts (billing, operations, security) to distribution lists. AWS uses those when it cannot reach the root mailbox. Do this in every account.

Turn on Cost Explorer. It takes up to 24 hours to populate. Create a monthly budget with an email alert at 50% and 100% of the expected bill, and a billing alarm on the `EstimatedCharges` metric. Enable Cost Anomaly Detection with a monitor on the workload account. Upgrade support to Business before you depend on the platform. Enterprise is the step up when you want a TAM and organizational support cases. Basic support is how a stuck Aurora cluster waits in a queue.

## 2. Lock root, then stop using it

Sign in as root once per account and do only this:

1. Enable MFA. A passkey or a hardware key is the bar. A virtual MFA app is the minimum if you have nothing else yet. One person must not be the only holder of the factor. The password manager entry records where the second factor is stored.
2. Confirm there are no root access keys. If signup or an old console flow created them, delete them. Root keys cannot be scoped and do not show up as an IAM user.
3. Sign out.

Day-to-day administration uses IAM Identity Center. Root is for the few tasks AWS still requires it for (closing an account, changing the support plan on some accounts, restoring a locked-down bucket policy when no IAM principal can). AWS Organizations can centrally manage member-account root credentials so those roots do not have standing passwords. Enable that in the management account once the organization exists, and keep a tested break-glass path: a hardware MFA device in a safe, and a permission set that is not used for daily work.

Do not create IAM users for humans in the workload account. The password policy this stack sets (`account.tf`) is the backstop for a break-glass IAM user if you truly need one in the management account. It is not the human identity system. One break-glass user, hardware MFA, credentials in the password manager, unused in the normal week, and an alarm on its console sign-in. No access keys on that user either.

## 3. Organization

In the management account, create the organization with all features, not only consolidated billing. Consolidated billing is included. You need service control policies.

```text
Root
  Security          log archive, security tooling
  Workloads
    Production      the Itachi account
  Sandbox           optional, with a spend SCP
```

Invite or create the member accounts from the management account (`aws organizations create-account`). Creating them from the workload account is the mistake `manage_organization` exists to prevent. Applying this repository with `manage_organization = true` in a member account fails. Applying it in the management account, with the flag on, tries to create or adopt the organization from the same state as the VPCs. Keep those apart. The flag stays false.

Enable service access, from the management account, for CloudTrail, Config, GuardDuty, Security Hub, Backup, and IAM Identity Center. Delegate administration:

- CloudTrail and the organization trail bucket: log archive account. The organization trail is the record a workload role cannot delete. Name it something other than `<name_prefix>-management` (default `itachi-management`). That name is the trail this stack creates inside the workload account, and the bucket policy is built from that string.
- GuardDuty, Security Hub, IAM Access Analyzer: security tooling account, auto-enabled for every account **except the Itachi workload account** until you have read the collisions section. Access Analyzer at the organization level is worth turning on. This stack does not create it.
- Do not delegate those services into the workload account. The workload account should not be able to disable the org trail.

### Service control policies

Attach the following to the Workloads OU, not to the management account. The management account is exempt from SCPs in the ways that matter during organization setup, and an SCP that locks the management account is how you lose the ability to fix the SCP.

The policy matches the intent of `aws_organizations_policy.guardrails` in `account.tf`. Two statements: stop a workload principal from switching off the audit services or leaving the organization, and deny every Region except the two this repository uses. Global services are exempted because their API calls are not region-scoped in the way the condition expects. The policy does not deny root (your break-glass path), and it does not deny `s3:BypassGovernanceRetention`. Administrators need that for a governed object. The instance roles simply do not have the permission.

It also does not require MFA on every action. That condition rejects the GitHub OIDC role, which has no MFA device, and the apply never runs.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "DenyAuditTamper",
      "Effect": "Deny",
      "Action": [
        "cloudtrail:StopLogging",
        "cloudtrail:DeleteTrail",
        "cloudtrail:UpdateTrail",
        "guardduty:DeleteDetector",
        "guardduty:DisassociateFromMasterAccount",
        "securityhub:DisableSecurityHub",
        "config:StopConfigurationRecorder",
        "config:DeleteConfigurationRecorder",
        "organizations:LeaveOrganization"
      ],
      "Resource": "*"
    },
    {
      "Sid": "DenyOtherRegions",
      "Effect": "Deny",
      "NotAction": [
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
        "chatbot:*"
      ],
      "Resource": "*",
      "Condition": {
        "StringNotEquals": {
          "aws:RequestedRegion": ["us-east-1", "us-west-2"]
        },
        "Null": {
          "aws:RequestedRegion": "false"
        }
      }
    }
  ]
}
```

`us-east-1` and `us-west-2` are default commercial Regions. Do not enable opt-in Regions. The SCP is the control. Disabling a default Region in the account console is unnecessary and has surprised operators who still had a global service depending on it.

A data perimeter is the next SCP-or-RCP, not a substitute for this one. AWS resource control policies can deny S3, KMS, Secrets Manager, and SQS access when the principal is outside your organization. Use the examples AWS publishes for resource control policies and test them in a sandbox account first. A wrong `aws:PrincipalOrgID` condition locks the state bucket against the terraform role, and the recovery path is root in the management account. This repository does not attach an RCP.

## 4. IAM Identity Center

Enable IAM Identity Center in the management account, home Region `us-east-1`. Point it at an external identity provider (Entra ID, Okta, Google Workspace) and turn on SCIM. Local Identity Center users are acceptable for a two-person start. They are not the production identity store: MFA policy, joiner-mover-leaver, and hardware keys belong at the IdP you already operate.

MFA is enforced at the IdP, for every human, including the platform group. Session duration on permission sets is four hours.

Permission sets, attached to groups, not to individuals:

| Permission set | Who | Accounts |
| --- | --- | --- |
| `PlatformAdmin` | The people who will apply this repository by hand the first time | Workload, and read-only on log archive |
| `ReadOnly` | Everyone who needs to see the account | Workload |
| `Billing` | Finance | Management |
| `BreakGlass` | Unused in a normal week. Alarm on assumption. | Management and workload |

`PlatformAdmin` can be `AdministratorAccess` for the first applies. This stack creates IAM roles, key policies, GuardDuty, and a Transit Gateway. A hand-written least-privilege policy for that surface is larger than the stack and is wrong on the first run. Tighten it after the graph is stable, and keep the GitHub role (below) as the principal that applies on `main`. Humans use Identity Center to build images, seed secrets, and recover. They do not own long-lived access keys.

There is no IAM user in the workload account for CI.

## 5. Quotas, before any launch

New accounts land with a low quota for "Running On-Demand G and VT instances". `m7g` is in that family. The default is often too small for three `m7g.large` servers plus the minimum client pools, and on a brand-new account it can be zero. The Standard instance quota (A, C, D, H, I, M, R, T, Z) does not cover Graviton.

At the defaults in `variables.tf`, each Region needs on the order of:

- 6 vCPU for three `m7g.large` servers
- 48 vCPU for twelve `m7g.xlarge` app clients at the maximum
- 48 vCPU for twelve `m7g.xlarge` payment clients at the maximum

Request **128** now and **256** if you expect to sit near the maximum in both pools. Request it in `us-east-1` and in `us-west-2`. Quota is regional. An approval in the east does not unlock the west, and the west AMI copy still launches west instances.

```bash
aws service-quotas list-service-quotas \
  --service-code ec2 \
  --region us-east-1 \
  --query "Quotas[?contains(QuotaName, 'G and VT')].[QuotaName,QuotaCode,Value]" \
  --output table
```

Open the increase from Service Quotas against that quota code. Repeat for `us-west-2`. Wait until the status is approved. A support case is the fallback if the console will not take the number. Do not apply the platform while the request is pending. A partial apply leaves NAT gateways, a half-built global cluster, and an Auto Scaling group that cannot launch.

Also glance at, and raise only if the number is below what you need:

| Quota | You need, per Region | Notes |
| --- | --- | --- |
| EC2-VPC Elastic IPs | 3 | One per NAT gateway. The default 5 is enough until something else allocates EIPs. |
| NAT gateways per Availability Zone | 1 | Default is above this. |
| Interface VPC endpoints per VPC | 11 | The network module creates KMS, Secrets Manager, EC2, logs, monitoring, SSM, SSM messages, EC2 messages, STS, ECR API, and ECR DKR. Default 50. |
| VPCs per Region | 1 | |
| Application and Network Load Balancers | a handful | ALB plus two NLBs in the east, ALB plus one NLB in the west. |

While you are in the EC2 account settings, turn on:

- Block public access for AMIs
- Block public access for EBS snapshots
- IMDSv2 as the account default for new instances

Do not enable VPC Block Public Access in bidirectional mode on the workload account. The public subnets exist for the load balancers and the NAT gateways. Account-level BPA that refuses an internet gateway will make the edge unroutable, and the error looks like a Terraform bug.

## 6. State bucket

One bucket in the workload account, `us-east-1`, shared by the platform state (`itachi/platform/terraform.tfstate`) and the control-plane state (`itachi/control-plane/terraform.tfstate`). The key is already set in `versions.tf` and `control-plane/versions.tf`. `backend.hcl` supplies the bucket, the Region, and the KMS key ARN at `terraform init`.

The bucket name must be globally unique and must **not** start with `<name_prefix>-` (default `itachi-`). The replication role this stack creates can read every bucket with that prefix. `tfstate-<account-id>` is a fine name.

Do not enable object lock. Terraform's lock file (`use_lockfile`) has to be created and deleted. A governance lock on the state bucket turns a stuck lock into a recovery incident. Versioning is what protects you from a bad write.

Replace the two variables and run this from a principal that is allowed to administer the workload account. `us-east-1` does not take a location constraint on `create-bucket`.

```bash
export AWS_REGION=us-east-1
export ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
export BUCKET="tfstate-${ACCOUNT_ID}"

KEY_ID="$(aws kms create-key \
  --description "Itachi Terraform state" \
  --key-usage ENCRYPT_DECRYPT \
  --origin AWS_KMS \
  --query KeyMetadata.KeyId --output text)"

aws kms enable-key-rotation --key-id "$KEY_ID"
aws kms create-alias --alias-name alias/itachi-terraform-state --target-key-id "$KEY_ID"

KEY_ARN="$(aws kms describe-key --key-id "$KEY_ID" --query KeyMetadata.Arn --output text)"

aws s3api create-bucket --bucket "$BUCKET" --region us-east-1

aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

aws s3api put-bucket-versioning --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled

aws s3api put-bucket-ownership-controls --bucket "$BUCKET" \
  --ownership-controls 'Rules=[{ObjectOwnership=BucketOwnerEnforced}]'

aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration "{
  \"Rules\": [{
    \"ApplyServerSideEncryptionByDefault\": {
      \"SSEAlgorithm\": \"aws:kms\",
      \"KMSMasterKeyID\": \"${KEY_ARN}\"
    },
    \"BucketKeyEnabled\": true
  }]
}"

aws s3api put-bucket-lifecycle-configuration --bucket "$BUCKET" --lifecycle-configuration '{
  "Rules": [
    {
      "ID": "noncurrent",
      "Status": "Enabled",
      "Filter": {},
      "NoncurrentVersionExpiration": { "NoncurrentDays": 90 },
      "AbortIncompleteMultipartUpload": { "DaysAfterInitiation": 7 }
    }
  ]
}'
```

The key policy AWS attaches at creation allows the account root, which is enough for IAM policies in the same account to grant use. Add an explicit deny of non-TLS at the bucket:

```bash
aws s3api put-bucket-policy --bucket "$BUCKET" --policy "{
  \"Version\": \"2012-10-17\",
  \"Statement\": [
    {
      \"Sid\": \"DenyInsecureTransport\",
      \"Effect\": \"Deny\",
      \"Principal\": \"*\",
      \"Action\": \"s3:*\",
      \"Resource\": [
        \"arn:aws:s3:::${BUCKET}\",
        \"arn:aws:s3:::${BUCKET}/*\"
      ],
      \"Condition\": { \"Bool\": { \"aws:SecureTransport\": \"false\" } }
    }
  ]
}"
```

Write `backend.hcl` from `backend.hcl.sample` with this bucket and `KEY_ARN`. Do not commit it.

After the GitHub role in the next section exists, confirm that role can `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`, and `s3:ListBucket` on the bucket, and `kms:Decrypt`, `kms:Encrypt`, and `kms:GenerateDataKey` on the key. `DeleteObject` is required so a lock file can be released. Versioning means a deleted state object is still recoverable as a noncurrent version.

## 7. Do not pre-create these in the workload account

This state creates one of each. A second create fails, usually with an error that does not mention the resource you clicked in the console last week.

| Singleton | What to do instead |
| --- | --- |
| GuardDuty detector, both Regions | Leave it off. If the organization auto-enabled it, either disassociate this account from auto-enable before apply, or import the existing detector ids and delete the `aws_guardduty_detector` resources from a fork. Importing is the right call once the org detector is the one you want to keep. Doing both is not. |
| Security Hub, both Regions | Same. The standards subscriptions in `observability.tf` are Foundational Security Best Practices, CIS 3.0.0, and PCI DSS 4.0.1. |
| AWS Config recorder and delivery channel, both Regions | One recorder per Region. Global resource types are recorded only in `us-east-1`. An existing Control Tower recorder must be imported or removed. |
| S3 account public access block | This stack turns it on. Turning it on yourself is harmless only if you import it. |
| EBS encryption by default | Same. |
| IAM account password policy | Same. |
| SSM document `SSM-SessionManagerRunShell` | Often already present once someone opens Session Manager in the console. If apply says the document exists, import it in both Regions. |

CloudTrail is not on that list. An organization trail in the log archive account and the workload trail `<name_prefix>-management` (default `itachi-management`) are supposed to both exist. Do not pre-create a trail of that name in the workload account.

## 8. GitHub OIDC and the terraform role

In the workload account, IAM → Identity providers → Add provider → OpenID Connect.

- Provider URL: `https://token.actions.githubusercontent.com`
- Audience: `sts.amazonaws.com`

Use the console rather than pinning a thumbprint copied from a blog. GitHub has rotated that thumbprint before.

Create a role, `itachi-terraform`, trusted by that provider. The workflow uses one role for plan and apply (`vars.AWS_PLAN_ROLE_ARN`). Trust only `main` of this repository. Replace `ORG/itachi` with the real GitHub path.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": "repo:ORG/itachi:ref:refs/heads/main"
        }
      }
    }
  ]
}
```

Attach `AdministratorAccess` for the first applies, for the same reason as the human permission set. Set the role's maximum session duration to **at least two hours**. The default one hour expires while an Aurora global cluster is still being created, and the apply dies holding locks. The GitHub environment is the human gate, not a second MFA prompt inside the role.

No AWS access keys in GitHub secrets. The workflow already requests `id-token: write` and assumes the role.

In the GitHub repository settings:

- Environment `production`, required reviewers on, deployment branch `main` only.
- Actions variables (not secrets): `AWS_PLAN_ROLE_ARN`, `SERVER_AMI_ID`, `CLIENT_AMI_ID`, `ACM_CERTIFICATE_ARN`, `ACM_CERTIFICATE_ARN_WEST`, `TF_STATE_BUCKET`, `TF_STATE_KMS_KEY_ARN`.
- `TF_APPLY` set to `true` only after a plan on `main` has been read by a human. Until then the workflow plans and stops.
- Branch protection on `main`: pull request required, the Validate and Scan checks required, no force-push.

The first apply is from a laptop, with Identity Center credentials, not from CI. CI does not have AMI ids or certificate ARNs until you have built them. After that apply is stable, put the ids into the Actions variables and let `main` plan.

## 9. Certificates, DNS, and the proxy

Request a public ACM certificate in `us-east-1` and another in `us-west-2` for the names the proxy will present. Certificates are regional. The east ARN does not attach to the west load balancer. Wait until both are `ISSUED`. Pending validation fails the listener creation in a way that looks like a Terraform timeout.

Validate with DNS at the public DNS host. The private zone (`private_zone_name`, default `itachi.network`) is created by this stack and is the wrong place for ACM validation records.

The reference puts a proxy (Cloudflare, or anything that publishes its egress ranges) in front of the ALB:

- TLS from client to proxy, and TLS from proxy to the ALB (Full strict, if the proxy has that mode). The origin certificate is the ACM certificate, not a certificate Traefik fetches. Traefik listens on HTTP 8080 inside the VPC.
- `edge_ingress_cidrs` is that proxy's published IP list, updated when they publish a new one. Include IPv6 ranges only if you intend to serve IPv6. `::/0` is refused.
- Leave the list empty for the first apply. The security group then has no ingress, which is what you want until the ALB DNS name exists and the proxy record points at it.
- `operator_cidrs` is the small set of networks operators egress from when they reach Boundary on 9200 and 9202. An office, a VPN concentrator, a known proxy. Empty until the controllers are up and you mean to open them.
- `allow_unrestricted_ingress` stays false.

The public application DNS record is not in this repository. After apply, `app_load_balancer_dns_primary` and `app_load_balancer_dns_secondary` are the origins. Point the proxy at them. Do not latency-route writes at both Regions. Aurora and Boundary are active-passive, writer in `us-east-1`.

`boundary_api_hostname` is the name on the controller certificate and the OIDC callback. Create that DNS record when you open operator access, pointing at `boundary_load_balancer_dns_primary`. Changing the name later rolls the servers.

Create the human OIDC client in your IdP before the control-plane apply. The issuer must be the human provider. A validation in `control-plane/variables.tf` rejects `token.actions.githubusercontent.com`. The callback URL is `boundary_api_url`. You need the client id, the client secret, and a group claim for operators. Store the client secret in the password manager and pass it as a variable when you apply `control-plane/`. It does not go in `terraform.tfvars` in the platform root, and it does not go in git.

## 10. Images

Build from `packer/hashistack.pkr.hcl` in `us-east-1`, with Identity Center credentials that can create instances and AMIs in the workload account.

- `ssh_cidr` is your current address as a `/32`. Packer opens SSH to the temporary build instance from that CIDR only.
- The client build requires `NOMAD_DRIVER_SHA256`. Look up the checksum from the plugin release you intend to pin and pass it in the environment. The build will not fetch an unverified driver.
- Record the two AMI ids. They go in `terraform.tfvars` as `server_ami_id` and `client_ami_id`. Both are us-east-1 ids. The platform copies them to `us-west-2`.

A new bootstrap script is a new image. User data only selects ARNs and flags.

## 11. Order, end to end

1. Management account, root MFA, no root keys, alternate contacts, billing alarm, budget, support plan.
2. Organization, OUs, member accounts, organization trail in the log archive account.
3. SCPs on the Workloads OU.
4. IAM Identity Center, external IdP, MFA, permission sets.
5. Graviton quota approved in both Regions. Account-level public-AMI and public-snapshot blocks. IMDSv2 default. VPC Block Public Access left off.
6. State bucket and KMS key. `backend.hcl` written locally.
7. GitHub OIDC provider, `itachi-terraform` role, session duration at least two hours. GitHub environment and variables. `TF_APPLY` still false.
8. ACM certificates `ISSUED` in both Regions.
9. Packer AMIs. `terraform.tfvars` filled in. `edge_ingress_cidrs` and `operator_cidrs` empty.
10. Platform apply from a laptop. Seed secrets. Initialize Vault and Boundary. Control-plane apply. ACL procedure, in that order. The commands are in the [README](../README.md#bring-up).
11. Point the proxy at the ALB. Set `edge_ingress_cidrs` and `operator_cidrs`. Apply again.
12. Put the AMI ids and certificate ARNs into GitHub variables. Read a plan on `main`. Only then set `TF_APPLY` to `true`.

## What this stack will set for you

Once the apply runs in the workload account, you do not also click these on: S3 public access block, default EBS encryption, the IAM password policy, CloudTrail `<name_prefix>-management` (default `itachi-management`), Config and its rules, GuardDuty and the four features, Security Hub and the three standards, the alarm topics, AWS Backup, and the Session Manager document. If a click-ops version already exists, import it or remove it before apply. Do not import it and also let Terraform create a second one.

## What remains a program, not a module

A BAA with AWS, a penetration test, access reviews, vendor review, training, and an evidence window are how SOC 2, HIPAA, and PCI DSS actually get attested. The controls in this repository are necessary and they are not sufficient. [docs/AUDIT_REPORT.md](AUDIT_REPORT.md) is the list of residual technical gaps, including governance-mode retention, Vault not replicating across Regions, and Consul ACLs staying off until the printed procedure is followed.
