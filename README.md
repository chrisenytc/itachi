![Itachi](banner.png)

<div align="center">

[![Itachi](https://github.com/chrisenytc/itachi/actions/workflows/terraform.yml/badge.svg)](https://github.com/chrisenytc/itachi/actions/workflows/terraform.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE) [![Terraform](https://img.shields.io/badge/Terraform-1.17.3-844FBA?logo=terraform&logoColor=white)](versions.tf) [![AWS provider](https://img.shields.io/badge/AWS%20provider-6.75-FF9900?logo=amazonaws&logoColor=white)](https://registry.terraform.io/providers/hashicorp/aws/latest)

</div>

# Itachi

> Opinionated reference infrastructure for a production AWS platform on the HashiCorp stack.

## Introduction

Two Regions, `us-east-1` and `us-west-2`. Private compute. A public edge that is only a load balancer and a web application firewall. A control plane of Consul, Vault, Nomad, and Boundary, three nodes per Region, one voter in each Availability Zone. Client pools scale. The control plane does not.

This is the shape to have in place before the account is large: separate failure domains, separate instance roles, customer-managed keys, and a workload identity per job. Growing it is a quota increase and a scaling action. Redesigning it later, under traffic, is how raft clusters and payment paths get compromised.

The defaults are the reference tenant. [Customization](#customization) is how you change the prefix, the private zone, the Nomad issuer, the container image, and the public hostname.

Itachi does not certify SOC 2, HIPAA, or PCI DSS. [docs/AUDIT_REPORT.md](docs/AUDIT_REPORT.md) lists the technical controls and the gaps an audit still has to cover. Do not describe the stack as active-active. Aurora is a writer plus a reader. Vault is one raft cluster per Region, and Vault OSS does not replicate. Boundary controllers run only in `us-east-1`.

## Start here

Apply this repository only after the account foundation in [docs/AWS_ACCOUNT.md](docs/AWS_ACCOUNT.md) exists. That work is manual on purpose. Terraform cannot create the account it runs in, the organization that guards it, the identity provider humans use, or the bucket that holds its own state.

At the default sizes the idle footprint is a few thousand US dollars a month: six NAT gateways, interface endpoints in both Regions, a Transit Gateway, Aurora Serverless v2 held at a production floor, and Graviton nodes that are not allowed to scale to zero. A new account will also refuse the Graviton launches until a quota increase lands. Read the account guide before the first `terraform apply`.

## Customization

Set the platform values in `terraform.tfvars`, copied from `terraform.tfvars.sample`. That file is gitignored. Leave a value unset to keep the default.

| Variable | Default | What it sets |
| --- | --- | --- |
| `name_prefix` | `itachi` | Names of roles, groups, buckets, key aliases, log groups, and secrets. CloudTrail is `<prefix>-management`. Datacenters are `<prefix>-dc1` and `<prefix>-dc2`. The replication role can read every bucket named `<prefix>-*`, so the state bucket must not use that prefix. 1–16 characters, starting with a letter, lowercase letters, digits, and hyphens, and not ending in a hyphen. A longer prefix overflows the 32-character load balancer name limit. |
| `private_zone_name` | `itachi.network` | The private hosted zone. Workers dial `boundary-cluster.<zone>:9201`. When `boundary_api_hostname` is empty, the API record is `boundary.<zone>`. |
| `nomad_issuer` | `https://nomad.itachi.internal` | The OIDC issuer Nomad advertises. Vault binds the same value. |

`control-plane/` has its own `name_prefix` and `nomad_issuer`. Pass the same two values you applied here. Vault rejects Nomad tokens when the issuer differs, and the job policies will not be the ones the Nomad jobs request.

`scripts/seed-secrets.sh` reads `NAME_PREFIX` from the environment and defaults to `itachi`. Set it to the same prefix before it writes `NAME_PREFIX/consul/server` and `NAME_PREFIX/consul/client`.

Nomad jobs are submitted separately. They are not rendered by Terraform. Every job takes `name_prefix`. The service jobs also take `image`. GraphQL and webhooks take `public_hostname`, and that name has to be on the ACM certificate.

| Job variable | Default | Jobs |
| --- | --- | --- |
| `name_prefix` | `itachi` | All of them. Datacenters, Vault policy names, and secret paths are built from it. |
| `image` | `ghcr.io/chrisenytc/amaterasu:latest` | GraphQL, webhooks, auth, wallet, payment rails. |
| `public_hostname` | `skynet.example.com` | GraphQL and webhooks. |

```bash
nomad job run \
  -var name_prefix=itachi \
  -var image=ghcr.io/chrisenytc/amaterasu:latest \
  -var public_hostname=skynet.example.com \
  jobs/gateways/graphql.nomad.hcl
```

Pull credentials are still written into containerd at boot from the registry secret. The `image` variable does not expand a token inside the driver block.

These stay fixed, including when `name_prefix` changes:

- `/etc/itachi`, `/opt/itachi`, the `itachi-tls` group, and the systemd unit names. They are the install layout baked into the AMI.
- State keys `itachi/platform/terraform.tfstate` and `itachi/control-plane/terraform.tfstate`.

Changing `name_prefix` or `private_zone_name` on an existing state replaces buckets, secrets, roles, and the hosted zone. Object-lock buckets cannot be renamed. Treat that as a new state. A `name_prefix` other than `itachi` also needs a new Packer image: the CloudWatch agent reads `NAME_PREFIX` from user data, and an image built before that reads `/itachi/` only.

## What is opinionated

| Choice | Why |
| --- | --- |
| Two Regions, three Availability Zones each | A raft group of three needs one voter per zone. Two zones cannot lose a zone and keep quorum. |
| `us-east-1` writes, `us-west-2` reads | Aurora Global Database and Boundary are active-passive. Publishing both Regions as writers sends writes at a reader. |
| HashiCorp stack on EC2, not Kubernetes | Consul, Vault, Nomad, and Boundary are the scheduler, the mesh, the secret store, and the access path. Another orchestrator would duplicate them. |
| Amazon Linux 2023 on Graviton (`m7g`) | One OS, one CPU architecture, AMIs built by Packer. `t4g` cannot carry Vault, Consul, Nomad, and Boundary. |
| Boundary, no public SSH, no VPN | Operators reach nodes through an identity-aware proxy. Security groups for port 22 are not on `0.0.0.0/0`. |
| A proxy you run in front (the reference assumes Cloudflare) | The load balancer is an origin. `edge_ingress_cidrs` should be that proxy's published ranges. Empty means the edge is closed. |
| Workload account, not the management account | Organizations, SCPs, and IAM Identity Center live in a management account. This state defaults `manage_organization` to false so a workload apply cannot accidentally create an organization. |
| Customer-managed keys, one concern each | Audit, data, EBS, RDS, and Vault seals are separate keys. Boundary's worker, root, and recovery keys are multi-Region because workers in the west must use the same material as controllers in the east. Vault seal keys are not replicas of each other. |
| Secrets Manager for values, Terraform for containers | A secret version written by Terraform is stored in the state file. Nodes fail closed until `scripts/seed-secrets.sh` has run. |
| Fixed three servers, scaling clients | `min`, `max`, and `bootstrap_expect` are all 3. A raft group of a moving size loses quorum. |
| Payment pool isolated | Its own Auto Scaling group, its own security group, its own instance role. It is not registered with the public load balancer and it cannot decrypt the Boundary worker key. |

## How a request moves

```text
Internet
  -> proxy (Cloudflare or equivalent, not managed here)
    -> ALB :443, TLS terminated, WAF attached
      -> Traefik on app nodes, HTTP :8080, health :8082

Operators
  -> Boundary NLB :9202 (ingress workers on app nodes)
  -> Boundary NLB :9200 (controllers, us-east-1 only)

Workers in both Regions
  -> boundary-cluster.itachi.network:9201
    -> internal NLB in us-east-1
      -> controllers, which are the only thing that dials Aurora
```

Private traffic between the Regions goes over a Transit Gateway and is limited to the two VPC CIDRs, `10.0.0.0/16` and `10.1.0.0/16`. There is no default route to the gateway. Internet egress stays on the NAT gateway in the same Availability Zone, so a gateway outage does not black-hole image pulls and a NAT outage does not black-hole Consul between Regions.

Payment workloads run on their own Auto Scaling group. They are not registered with the public load balancer and they do not run a Boundary worker.

## How the pieces work

### Account guardrails this state does own

Applied inside the workload account, in both Regions where the control is regional:

- Account-level S3 public access block, and EBS encryption by default. A bucket or volume created by hand later still starts closed.
- IAM account password policy, as a backstop for a break-glass user. Humans belong in IAM Identity Center. An SCP that requires MFA on every API call is rejected here: it also rejects the CI role, which has no MFA device.
- One multi-Region CloudTrail (`itachi-management`) with log-file validation, a customer-managed key, and a CloudWatch subscription.
- AWS Config in both Regions. Global resource types are recorded only in `us-east-1`. Recording them twice creates conflicting configuration items. Managed rules cover public S3, encryption, flow logs, open SSH, and the password policy. The rules are declared here. They are not a conformance pack fetched from someone else's bucket.
- GuardDuty in both Regions, with S3 data events, EBS malware protection, RDS login events, and Lambda network logs. Findings go to SNS.
- Security Hub, subscribed to Foundational Security Best Practices, CIS 3.0.0, and PCI DSS 4.0.1. A subscription is not a passing assessment. If apply returns an unknown standard, the ARN in `observability.tf` is the line to change.
- Session Manager preferences in the document `SSM-SessionManagerRunShell`. If that document already exists, import it before apply.

Leave `manage_organization` false. The organization and the region SCP are created by hand in the management account. The policy in `account.tf` is there so the intent is reviewable, and so a management-account apply can turn it on deliberately. Creating an organization from a member account fails. Applying this state in an account that already has an organization, with the flag on, tries to adopt it.

### Network

`modules/network` is one Region: subnets, one NAT per zone, gateway and interface endpoints, NACLs, and flow logs. The root module calls it twice, with two providers. A `for_each` across Regions cannot set the provider.

Subnets are keyed by Availability Zone name. Public subnets are `/24` and hold only load balancers and NAT gateways. Private subnets are `/20` (about four thousand addresses each) for clients. Raft voters are one per private subnet, which is why there are three of each.

Interface endpoints keep KMS, Secrets Manager, EC2, CloudWatch Logs, monitoring, SSM, STS, and ECR on the Amazon network. The S3 gateway endpoint is what image layers and raft snapshots should use. NAT remains for destinations that have no endpoint.

NACLs are stateless. Private ingress allows ephemeral TCP back from the internet, the peer CIDR, and UDP 123 to the link-local time service. Least privilege stays in the security groups. A NACL cannot express "reply to the connection I opened." The default security group, default NACL, and default route table are closed. Instances never receive a public IP.

Flow logs go to CloudWatch for 90 days and to S3 for seven years. VPC DNS query logs are on.

Changing a CIDR replaces the VPC. The two `/16`s must not overlap. The rest of `10.0.0.0/8` is left free for a later environment. If an account has an Availability Zone disabled, override `primary_azs` and `secondary_azs` together with the subnet lists in `locals.tf`. The lists are positional. Do not switch zone selection to a data source that sorts at plan time: a change in AWS's ordering would replace the subnets.

### Compute and images

Packer (`packer/hashistack.pkr.hcl`) builds both AMIs in `us-east-1` from Amazon Linux 2023 ARM64. The temporary build instance allows SSH only from `ssh_cidr`. There is no `0.0.0.0/0` default. The client image refuses to build unless `NOMAD_DRIVER_SHA256` is set. The build does not download an unverified plugin.

AMIs are regional. This stack copies the us-east-1 ids into `us-west-2` and re-encrypts the copy with the west EBS key. Pass the east ids. A west id in `server_ami_id` will not launch in the east, and the copy would be a copy of a copy.

Six Auto Scaling groups:

| Group | Size | Registered with |
| --- | --- | --- |
| Servers, each Region | Fixed 3. No CPU scaling. | Boundary API and the internal cluster NLB, east only. West servers have no load balancer. |
| App clients, each Region | 3 to 12, target tracking at 60% CPU | Public ALB and the Boundary worker NLB |
| Payment clients, each Region | 3 to 12, target tracking at 60% CPU | Nothing public |

`desired_capacity` is ignored after create, so a scaling action is not reset on the next apply. Health checks are EC2, not the load balancer. The load balancer does not know if raft is healthy and would replace nodes that are still joining. The grace period on servers is 15 minutes.

Launch templates use `latest_version`. Volumes are gp3, encrypted with the regional customer-managed key. IMDSv2 is required and the hop limit is 1, so a container cannot reach instance metadata. Jobs that need AWS call Vault or use credentials written at boot. They do not assume the instance role from inside the task.

User data is `templates/userdata.sh.tftpl`. It writes ARNs and flags to `/etc/itachi/bootstrap.env` and execs a script baked into the AMI. It does not contain passwords. Bootstrap behavior lives in `scripts/server-bootstrap.sh` and `scripts/client-bootstrap.sh`. A change to those scripts, to unit names, or to paths requires a new AMI, then a new AMI id. A change to which secret or which KMS key a node uses is user data, and the Auto Scaling group rolls it.

Servers run Consul, Vault (integrated raft, sealed with that Region's KMS key), Nomad, and, in `us-east-1` only, Boundary. Clients run Consul and Nomad. App clients also run a Boundary ingress worker. Payment clients do not. Consul and Nomad ACLs are off until the cluster has three voters. Enabling them at boot, before a token exists, splits the cluster. `scripts/bootstrap-acls.sh` prints the later procedure and refuses to perform it.

Certificates on the servers last 90 days and a weekly timer renews them. Raft snapshots are a systemd timer, hourly, written to S3. They are not a Nomad job. A Nomad job cannot snapshot the servers if Nomad is what is down. Vault snapshots wait until an operator has placed a token on the node. That token is not in Terraform and not in user data.

### Identity

Six instance roles, three per Region. Servers can describe instances (Consul retry-join by tag), read the server secret, unseal Vault with this Region's key, and write this Region's raft snapshots under their own prefix. Only `us-east-1` servers can read the RDS-managed database secret and use the Boundary root and recovery keys. West server roles are not granted those keys until a failover is declared. A new root key cannot read the existing database.

Application clients get the client secret, the registry secret, and the worker-auth key. Payment clients get the client secret and the registry secret. They do not get the worker-auth key, so a tampered user-data flag still cannot register them as workers.

`ec2:DescribeInstances` cannot be scoped to a tag. The compensating control is the security group and the interface endpoint: the credential cannot do anything else useful. The assume-role policy requires `aws:SourceAccount`. `aws:SourceArn` is intentionally absent. The instance ARN does not exist at the moment the role is assumed, and launches fail closed.

The CI role is not in this state. Create it by hand. See the account guide. The workflow assumes it with GitHub OIDC. There are no static access keys.

### Secrets

Terraform creates three secret containers and their `us-west-2` replicas:

| Secret | Who can read it | Contents |
| --- | --- | --- |
| `itachi/consul/server` | Server roles | Gossip keys, CA certificate, CA private key |
| `itachi/consul/client` | Client roles | Gossip key and CA certificate. No private key. |
| `itachi/registry` | Client roles | Image registry username and password |

`scripts/seed-secrets.sh` writes the first Consul version from a workstation after apply. Re-running it rotates the CA. Plan a roll of the Auto Scaling groups afterwards. Registry credentials are a separate `put-secret-value`. Client nodes write them into containerd at boot. A token inside a Nomad job spec is readable by anyone who can read Nomad, and Nomad does not expand it inside the driver block anyway.

The RDS master password is `manage_master_user_password`. RDS stores it in Secrets Manager. It never enters this state or user data. Rotation is not automated. A rotator that has not been rehearsed locks Boundary out of its database.

The Consul CA private key sits on the three servers. That is a Consul design constraint. An HSM or ACM Private CA is a different bootstrap, not a flag.

### Data

Aurora PostgreSQL Global Database, engine pin `16.8`. Confirm the version with `describe-db-engine-versions` in both Regions before apply. AWS removes minor versions, and the pin is a choice, not a discovery. The parameter group family is derived from the major version. Move them together.

The writer is `us-east-1`. `us-west-2` is a reader. Two Serverless v2 instances per Region, minimum 2 ACU, maximum 16. A single instance makes failover depend on Aurora creating a replacement. 0.5 ACU is a development size and drops the cache. Connections require TLS (`rds.force_ssl`). `log_statement` is `ddl`. `all` would write queries that can contain session material. Connections, disconnections, and statements slower than one second are still logged.

Backups are 35 days. Deletion protection is on. The final snapshot identifier is static. Performance Insights is kept 731 days. IAM authentication is on. `apply_immediately` is off.

Controllers run only next to the writer. Pointing them at the reader accepts connections and then fails writes.

### Edge

`modules/edge` exists so the west load balancer cannot be created in the east by a missing provider. Each Region gets:

- A public application load balancer. TLS policy `ELBSecurityPolicy-TLS13-1-2-Res-2021-06`, HTTP redirected to HTTPS, invalid headers dropped, desync mitigation at its strictest, deletion protection on. TLS 1.3-only was rejected because webhook senders and corporate proxies still negotiate 1.2, and PCI DSS 4.0 still accepts 1.2.
- A regional WAF on that load balancer. Managed rule groups run in block mode (IP reputation, common rules, known bad inputs, SQLi, Linux) plus a rate limit. The log group must be named `aws-waf-logs-*`. Any other prefix is rejected.
- A public Network Load Balancer for Boundary. API on 9200 and workers on 9202 in the east. The west NLB has workers only.

The internal cluster load balancer (port 9201) is created only in `us-east-1`. Workers in both Regions dial `boundary-cluster.<private_zone_name>`, which aliases that load balancer. Do not point it at the public NLB. The public path is for operators and is restricted to `operator_cidrs`.

Access logs go to a bucket with SSE-S3. A customer-managed key on an ELB log bucket stops delivery. Plan-time checks refuse `0.0.0.0/0` and `::/0` on the edge and on Boundary unless `allow_unrestricted_ingress` is set. Leave it false. Empty CIDR lists leave the edge closed, which is the right first apply.

ACM certificates are regional and are inputs. The east ARN will not attach to the west load balancer. Terraform does not request them. DNS validation happens at the public DNS host before apply.

### DNS

`private_zone_name` (default `itachi.network`) is a private hosted zone associated with both VPCs. It is not the public application zone, and the records are not a failover product. `boundary-cluster.<zone>` is the worker address. `boundary.<zone>` is used only when `boundary_api_hostname` is empty, and that name resolves inside the VPCs.

Set `boundary_api_hostname` to the public name operators and the OIDC redirect use. The name is a certificate SAN on the servers, so changing it rolls them, and the public DNS record and the OIDC callback have to move with it.

### Storage, backup, detection

Buckets: versioning, TLS required, public access blocked, ownership enforced, seven-year lifecycle. Audit and backup buckets use object lock in governance mode. Object lock cannot be turned on later. It replaces the bucket. Governance mode can be bypassed by an administrator, and CloudTrail records that. Compliance mode was rejected because it cannot be removed, including after a mistake. Seven years covers a six-year documentation retention period and PCI's one-year minimum.

Replication does not copy delete markers. Emptying a bucket in one Region must not empty the copy. KMS replicas set `replica_kms_key_id` and the source selection criteria. Without those, AWS skips every encrypted object and the replica looks healthy while empty. The replication role matches `arn:aws:s3:::<name_prefix>-*` (default `itachi-`). Do not create unrelated buckets with that prefix in this account, including the Terraform state bucket.

Two access-log buckets per Region point at each other. A bucket cannot usefully log to itself.

AWS Backup vaults are locked in governance mode. `changeable_for_days` is omitted on purpose. Setting it starts a clock, and when the clock ends the lock becomes compliance mode and cannot be removed, including by root. Daily recovery points are kept 35 days. Weekly points are kept 2555 days and copied to the other Region. Selection is the tag `Backup=true`, which the compute module sets on volumes and `database.tf` sets on Aurora.

West raft snapshots are written to the us-east-1 bucket, because an SSE-KMS key must live in the bucket's Region. The west role can decrypt that key and can write only the `usw2/` prefix.

### Control plane state

`control-plane/` is a second Terraform root and a second state key (`itachi/control-plane/terraform.tfstate`). It manages Vault policies, Consul intentions, and Boundary grants. It is applied after Vault is initialized and `boundary database init` has been run, from a machine that can reach those APIs (a Boundary tunnel, or a server). CI validates this directory and does not apply it.

Each Nomad job gets one Vault policy and one JWT role whose bound claim is the real job id. A shared base policy is how every job ends up with every database role. The JWKS URL is Nomad on the same node as Vault, verified with the operator-supplied CA. `bound_issuer` is `nomad_issuer` (default `https://nomad.itachi.internal`). Pass the same value to `control-plane/`. Payment tokens live 15 minutes. The others live one hour.

The database secrets engine is created only when `database_host` is set. A placeholder hostname would make Vault hand out credentials for a database that does not exist.

Consul intentions default to deny. The GraphQL gateway is allowed to the gRPC services. Boundary human login is an OIDC issuer you supply. `token.actions.githubusercontent.com` is rejected: that is the CI identity, not a human. The database target has no principals until `database_operator_filter` is set. Session limits are one connection and one hour (thirty minutes for the database).

### Jobs

| File | What it is |
| --- | --- |
| `jobs/system/traefik.nomad.hcl` | System job on `node.class = app`. Ports 8080 and 8082. No ACME, no dashboard. |
| `jobs/system/internal-ui.nomad.hcl` | Internal HashiCorp UIs on port 8088, reached through Boundary. |
| `jobs/gateways/graphql.nomad.hcl` | Public-facing gateway. |
| `jobs/gateways/webhooks.nomad.hcl` | Webhook gateway. |
| `jobs/grpc/auth.nomad.hcl` | gRPC auth service. |
| `jobs/grpc/wallet.nomad.hcl` | gRPC wallet service. |
| `jobs/grpc/payment_rails.nomad.hcl` | gRPC payment rails. Schedule this on the payment node class. |
| `jobs/system/autoscaler.nomad.hcl` | A note. Do not submit it. Scaling is the Auto Scaling target-tracking policy. |

Image pull uses containerd credentials written at boot. The application database behind Vault's database engine is not created by the platform root. Leave `database_host` unset until that database exists.

## What you do by hand

These exist before `terraform apply`, or the apply has nothing correct to attach to. The procedure, the CLI, and the collisions with resources this state creates itself are in [docs/AWS_ACCOUNT.md](docs/AWS_ACCOUNT.md).

| Done by hand | Where | Why Terraform does not do it |
| --- | --- | --- |
| Management account, workload account, log-archive account | Organizations | This state runs in the workload account. `manage_organization` stays false. |
| Root MFA, no root access keys, alternate contacts, billing alarms, budgets | Every account | Root and billing are outside the workload graph. |
| IAM Identity Center, an external IdP, MFA at the IdP, permission sets | Management account | Humans are not IAM users in the workload account. |
| Region and audit-tamper SCPs on the workloads OU | Management account | The same intent is in `account.tf` for review. Attaching it from the workload account is the wrong direction. |
| Service quota for Graviton On-Demand in both Regions | Workload account | New accounts cannot launch the default instance types. Apply before the increase is approved fails halfway. |
| State bucket and its KMS key | Workload account, `us-east-1` | Terraform cannot create the bucket it stores its own state in. The name must not start with `<name_prefix>-` (default `itachi-`). No object lock. |
| GitHub OIDC provider and the terraform role | Workload account | The workflow reads `vars.AWS_PLAN_ROLE_ARN`. Trust is limited to this repository's `main` branch. |
| ACM certificates, DNS validation, status `ISSUED` | Both Regions | Certificates are inputs. The public zone is not this private zone. |
| `edge_ingress_cidrs` and `operator_cidrs` | `terraform.tfvars` | Empty is closed. `0.0.0.0/0` is refused. |
| Packer AMIs | `us-east-1` | The platform copies them west. It does not build them. |
| Human OIDC application for Boundary | Your IdP | Required before the control-plane apply, not before the platform apply. |

Do not pre-create, in the workload account, the singletons this state creates: the GuardDuty detectors, Security Hub, the Config recorders, the S3 account public access block, default EBS encryption, the IAM password policy, or a customer-owned `SSM-SessionManagerRunShell`. One of each is allowed per account per Region. Pre-creating them makes the first apply fail. Organization auto-enable for GuardDuty, Security Hub, and Config should exclude this account until you have decided to import those resources instead.

## Bring-up

1. Finish [docs/AWS_ACCOUNT.md](docs/AWS_ACCOUNT.md). Confirm Aurora engine `16.8` is offered in both Regions:

   ```bash
   aws rds describe-db-engine-versions \
     --engine aurora-postgresql \
     --engine-version 16.8 \
     --region us-east-1 \
     --query 'DBEngineVersions[].EngineVersion'

   aws rds describe-db-engine-versions \
     --engine aurora-postgresql \
     --engine-version 16.8 \
     --region us-west-2 \
     --query 'DBEngineVersions[].EngineVersion'
   ```

2. Build AMIs with `packer/hashistack.pkr.hcl`. Pass `ssh_cidr`. The client build also needs `NOMAD_DRIVER_SHA256`. The AMIs are built in `us-east-1`.
3. Copy `terraform.tfvars.sample` to `terraform.tfvars` and set the AMI ids and the ACM certificate ARNs. Copy `backend.hcl.sample` to `backend.hcl`. Both files are gitignored.
4. `terraform init -backend-config=backend.hcl` and apply the platform. Use Terraform `1.17.3`. An existing state from a previous layout cannot be adopted. There are no `moved` blocks. This is a new graph.
5. `scripts/seed-secrets.sh`. Nodes fail closed until this has run. Then start a rolling instance refresh so the groups read the new secret versions.
6. On one `us-east-1` server, after you are on it through Boundary or Session Manager: `vault operator init` and `boundary database init`. Store the output in a password manager. It does not belong in this repository, in user data, or in CloudWatch.
7. Apply `control-plane/` after those commands have succeeded, with the variables in `control-plane/variables.tf`. CI validates that directory and does not apply it.
8. Run `scripts/bootstrap-acls.sh` and follow the printed procedure only after `consul operator raft list-peers` shows three voters. The script does not enable ACLs.

GitHub Actions on `main` runs format, validate, Trivy, and Checkov on every pull request. Plan runs on `main` when the production environment variables are set, using OIDC. Apply stays in that same job, against the plan just produced, and only when the repository variable `TF_APPLY` is `true`. A plan artifact handed to a second job is how an empty state gets applied.

## Operating

`make ssh` and `make uis` read target ids from the control-plane state. Authenticate to Boundary first (`boundary authenticate`). The internal UI listens on port 8088.

```bash
make ssh                  # a client in the pool, as ec2-user
make ssh HOST_ID=h_...    # one host
make uis                  # local proxy to the internal UIs
```

After apply, the platform outputs include the load balancer DNS names, the three NAT addresses per Region, and the private zone id. Allow-list every NAT address at partners. One address is not highly available. Secret values are not outputs.

## Changing it without breaking it

- A new secret in user data is a bug. Pass an ARN, and grant that ARN on the role that should read it. Granting it on all three roles collapses the separation.
- Boundary controllers in `us-west-2` require the west server role to gain the root and recovery keys, and they must keep using the reader only after a planned promotion. Do not start them against the reader.
- Renaming `local.cloudtrail_name` without the bucket policy, or the reverse, makes the trail unable to write. They are the same string so the policy can exist before the trail resource.
- `bootstrap_expect` is 3 because there are 3 servers. Changing one without the other prevents the cluster from bootstrapping.
- ELB log buckets stay on SSE-S3.
- Adding an Availability Zone means adding it to the variable and to the subnet lists together.
- West raft snapshots stay on the east bucket. An SSE-KMS key in the wrong Region does not encrypt objects there.

[docs/AUDIT_REPORT.md](docs/AUDIT_REPORT.md) is the longer list: what the previous tree got wrong, what replaced it, and the residual gaps (no Vault replication, ACLs off until the printed procedure, governance-mode object lock, no rehearsed RDS rotation, no Boundary session recording).

## Layout

| Path | What it is |
| --- | --- |
| `modules/network` | One Region: subnets, NAT per zone, endpoints, NACLs, flow logs |
| `modules/security` | Security groups for that Region |
| `modules/compute` | One Auto Scaling group |
| `modules/edge` | ALB, WAF, Boundary load balancers |
| `modules/kms`, `modules/s3_bucket` | Key and bucket defaults |
| `account.tf`, `observability.tf` | Account guardrails, CloudTrail, Config, GuardDuty, Security Hub |
| `keys.tf`, `secrets.tf`, `iam.tf` | Keys, secret containers, instance roles |
| `network.tf`, `compute.tf`, `edge.tf`, `dns.tf` | Regions, Transit Gateway, groups, DNS |
| `database.tf`, `storage.tf`, `backup.tf` | Aurora, buckets, AWS Backup |
| `control-plane/` | Vault policies, Consul intentions, Boundary grants. Own state |
| `scripts/` | Bootstrap and secret seeding. Bootstrap behavior changes require a new AMI |
| `jobs/` | Nomad jobs. `autoscaler.nomad.hcl` is a note, not a job |
| `packer/` | Server and client AMIs |
| `docs/AWS_ACCOUNT.md` | What you create by hand before the first apply |
| `docs/AUDIT_REPORT.md` | What changed, and why |

## Requirements

- Terraform `~> 1.17.3` (1.10 or newer is required for `use_lockfile`; this repo pins the 1.17 minor)
- AWS provider `~> 6.75`
- Packer with the Amazon plugin, for image builds
- HashiCorp Boundary CLI, for `make ssh` and `make uis`
- An AWS account prepared as in [docs/AWS_ACCOUNT.md](docs/AWS_ACCOUNT.md)

```bash
terraform fmt -check -recursive
terraform init -backend=false -input=false && terraform validate
terraform -chdir=control-plane init -backend=false -input=false
terraform -chdir=control-plane validate
```

## Project

Itachi is released under the [MIT license](LICENSE).

| | |
| --- | --- |
| Using it | This file, then [docs/AWS_ACCOUNT.md](docs/AWS_ACCOUNT.md) |
| Changing it | [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md) |
| Who reviews | [MAINTAINERS.md](MAINTAINERS.md) and [.github/CODEOWNERS](.github/CODEOWNERS) |
| Reporting a vulnerability | [SECURITY.md](SECURITY.md) |
| Expectations for participants | [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) |
| What shipped | [CHANGELOG.md](CHANGELOG.md) |
