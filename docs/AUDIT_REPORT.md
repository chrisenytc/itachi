# Itachi audit

Date: 8 December 2026. Terraform 1.17.3 and the AWS provider 6.75.0 both resolve and `terraform validate` succeeds for the platform root and for `control-plane/`. Nothing was applied.

This stack was rewritten because the previous one would not boot and did not do what the README said it did. The notes below are the defects, the replacements, and the limits. They are not a certification.

## Compliance

The code does not pass SOC 2, HIPAA, or PCI DSS. Those are audits of an organization: policies, access reviews, a BAA with AWS, a QSA for PCI, penetration tests, training, vendor review, and evidence over a period of time. Terraform can put the technical controls in place. It cannot produce the attestation.

What the controls line up with, if the rest of the program exists:

| Area | What this repository does | What it does not do |
| --- | --- | --- |
| Audit logging | One multi-Region CloudTrail with log validation, KMS, and object lock. Config in both Regions. Flow logs to CloudWatch (90 days) and S3 (7 years). VPC DNS query logs. Vault audit file shipped by the CloudWatch agent. | It does not review the logs. It does not alert on every PCI-relevant event beyond GuardDuty findings and one database CPU alarm. |
| Retention | Object lock governance and lifecycle at 2555 days, which covers HIPAA's six-year documentation retention (45 CFR 164.316) and PCI's one-year minimum. | Governance mode can be bypassed by an administrator. Compliance mode was rejected because it cannot be removed, including after a mistake. |
| Access control | Separate instance roles. No public SSH. Boundary for operators, fail-closed when `operator_cidrs` is empty. IMDSv2, hop limit 1. | No quarterly access review, no Identity Center configuration, no evidence of MFA for humans beyond the IAM user password policy. |
| Encryption | Customer-managed keys, rotation, 30-day deletion window. TLS on the edge (1.2 and 1.3). Aurora forced SSL. Consul and Vault TLS. | The CA private key sits on the three servers. That is a Consul design constraint, not a hardware security module. |
| Network | Private subnets, NAT per zone, gateway and interface endpoints, security groups per path, WAF on the application load balancer. | WAF is not a substitute for the proxy in front of the platform. `edge_ingress_cidrs` should be that proxy's ranges. Empty means the edge is closed. |
| Cardholder data | Payment tasks are constrained to the payment pool. That pool is not on the public load balancer and cannot use the Boundary worker key. Database logs are DDL, not every statement. | No cardholder-data flow is defined in this repository. A QSA still has to scope the application. `log_statement=all` was removed because it would have written queries that can contain PAN data. |

Security Hub is subscribed to the Foundational Security Best Practices, CIS 3.0.0, and PCI DSS 4.0.1 standard ARNs. If apply returns an unknown standard, the ARN in `observability.tf` is the line to change. A subscription is not a passing assessment.

## Defects in the previous tree

The README described Transit Gateway, active-active databases, GuardDuty, immutable backups, and Boundary-only access. The resources did not match.

- Terraform was constrained to `>= 1.5.0`. CI used 1.9.0. There was no remote backend, so plan and apply ran on different runners against empty local state.
- One AMI id was used in both Regions. AMIs are regional, so the west launch would fail.
- Servers were `t4g.small` and allowed to scale between 3 and 5. A raft group of a moving size loses quorum. Clients and servers shared one IAM role that could describe instances and do nothing else, so unseal, snapshots, and secrets were impossible.
- User data contained a generated database password. That password was also in Terraform state.
- The private NACL allowed in only from the VPC CIDR. NAT return traffic comes from public addresses and was dropped. Security group egress for nodes was HTTPS to the VPC CIDR only, so nodes could not reach AWS APIs or form a cluster across the gateway.
- The "public" load balancer was an internal network load balancer. TLS was going to be terminated by Traefik with Let's Encrypt on a read-only root filesystem, which cannot store the account file. The dashboard was insecure. The load balancer logs used a KMS-encrypted bucket, which AWS will not write to.
- Boundary's OIDC issuer was `https://token.actions.githubusercontent.com`. That is GitHub Actions. Session limits were unlimited. The database target was granted to every operator. Waypoint used the Boundary database with `sslmode=disable` and ran as root.
- Vault used Consul as its storage backend over plaintext, and one policy granted every Nomad job both database roles and a GitHub token. JWT bound claims used short names that are not the job ids. The JWKS URL was HTTP.
- Aurora was described as active-active. A global cluster is a writer and a reader. The previous cluster skipped the final snapshot, kept seven days of backups, logged every statement, and used a minimum of 0.5 ACU.
- S3 replication copied deletes, omitted the replica KMS key, and pointed some buckets at a key in the wrong Region. Object lock was not on. `force_destroy` was on for log buckets.
- GuardDuty used the `datasources` block, which the AWS provider has removed. There was no trail for the organization policy to protect. The organization was created from the workload stack.
- Nomad jobs referenced `${REGISTRY_TOKEN}` inside the driver config. Nomad does not expand that there. The autoscaler job referenced a Terraform variable and claimed the container could use the instance role. Hop limit 1 makes that false. Packer called `scripts/setup_server.sh`, and the file on disk is `setup-server.sh`. The CNI archive was extracted with an invalid `tar` invocation. The image tag said Ubuntu while the filter selected Amazon Linux 2023.

## What replaced it, and why

Terraform is pinned to `~> 1.17.3`. The AWS provider is `~> 6.75`. State is an S3 backend with `use_lockfile`, which is the native lock added in Terraform 1.10. Bucket and key are partial backend config so the account id is not in git. The control plane is a second state file so a Vault policy change cannot plan a VPC replacement, and so the network can be applied before Vault exists.

Modules are one concern each: key, bucket, network, security groups, compute, edge. Regions are two module calls with two providers. A `for_each` across Regions cannot set the provider, and an earlier draft of the edge would have created the us-west-2 load balancer in us-east-1. That is why `modules/edge` exists.

Network: three zones, one NAT each, subnets keyed by zone name so inserting one does not renumber the others. Private NACL allows ephemeral TCP back from the internet, the peer CIDR, and UDP 123 to the link-local time service. Least privilege stays in the security groups, because a NACL is stateless and cannot express "reply to the connection I opened." Default security group, default NACL, and default route table are closed. Interface endpoints cover the APIs the nodes call, with private DNS. The Transit Gateway routes only the other VPC's CIDR. A default route on the gateway would turn a NAT failure into a black hole, or a gateway route into an internet path.

Compute: three servers, minimum equal to maximum, no CPU scaling. Clients scale, and `desired_capacity` is ignored after create so a scaling action is not reset on the next apply. Launch template uses `latest_version` rather than the string `$Latest`, which Terraform cannot see change. Volumes are gp3 encrypted with the regional customer key. Health checks are EC2, not the load balancer, because the load balancer does not know if raft is healthy and would replace nodes that are still joining.

Identity: six roles. Servers can unseal Vault with their own Region's key, read the server secret, and write snapshots under their own prefix. Only us-east-1 servers can read the database secret and use the Boundary root and recovery keys. Application clients get the worker-auth key. Payment clients do not. The assume-role policy requires `aws:SourceAccount`. `aws:SourceArn` was not added: the instance ARN does not exist at the moment the role is assumed, and launches fail.

Secrets: Terraform creates the containers and the replica. `scripts/seed-secrets.sh` writes the version. The CA private key is not in the client secret. The database password is `manage_master_user_password`. User data is a list of ARNs.

Data: Aurora global cluster, writer in us-east-1, reader in us-west-2, two serverless instances per Region, minimum 2 ACU, 35-day backups, deletion protection, a static final snapshot id, Performance Insights for 731 days, IAM auth, and `rds.force_ssl`. `log_statement` is `ddl`. Controllers run only next to the writer. Pointing them at the reader accepts connections and then fails writes.

Vault on the node uses integrated raft storage and a per-Region seal key. The keys are not replicas of each other, because the clusters are not replicas. Vault OSS does not replicate. Boundary's worker-auth key is multi-Region, because workers in us-west-2 must authenticate to controllers in us-east-1 with the same key material. Root and recovery are multi-Region so a documented failover can start controllers in the west without minting a key that cannot read the database. West server roles are not granted those keys until that failover is declared.

Edge: public application load balancer, TLS policy `ELBSecurityPolicy-TLS13-1-2-Res-2021-06`, HTTP redirects to HTTPS, invalid headers dropped, desync mitigation strictest, deletion protection on. TLS 1.3-only was rejected because webhook senders and corporate proxies still negotiate 1.2, and PCI DSS 4.0 still accepts 1.2. WAF managed rule groups run in block mode, plus a rate limit. The log group is named `aws-waf-logs-*` because any other prefix is rejected. Access logs go to an SSE-S3 bucket. A customer key on that bucket stops delivery, which is the opposite of the control.

Buckets: versioning, TLS required, public access blocked, ownership enforced, seven-year lifecycle, object lock in governance mode on audit and backup buckets. Replication does not copy delete markers, and KMS replicas set `replica_kms_key_id` plus `source_selection_criteria`. Without those, AWS skips every encrypted object and the replica looks healthy while empty. Two access-log buckets per Region point at each other. A bucket cannot usefully log to itself. The replication role matches `arn:aws:s3:::<name_prefix>-*` (default `itachi-`) so the policy and the bucket do not form a dependency cycle. Do not create unrelated buckets with that prefix in this account.

Backups: AWS Backup vault lock in governance mode (the cooling-off argument is omitted; setting it ends in a lock that cannot be removed). Daily points kept 35 days, weekly points kept 2555 days, copied to the other Region. Selection is the tag `Backup=true`. Raft snapshots are a systemd timer on the servers, hourly. The previous Nomad cron expression was six fields and ran every minute, and it ran as a job that could not see the servers.

Detection: GuardDuty with S3, EBS malware, RDS login, and Lambda network features, findings to SNS. Config managed rules rather than a conformance pack fetched from an untrusted URL. Account-level S3 public access block and default EBS encryption in both Regions. The organization and the region SCP are off unless `manage_organization` is true. Creating an organization from a member account fails, and an SCP that requires MFA on every action rejects the CI role.

Jobs: one Vault policy per job, bound to the real job id, audience `vault.io`, issuer `nomad_issuer` (default `https://nomad.itachi.internal`). Payment tokens last 15 minutes. Traefik is on app nodes, ports 8080 and 8082, no ACME, no insecure API. The internal UI moved to 8088 and uses HTTPS upstreams. The autoscaler file is a comment. Image pull uses containerd credentials written at boot. A token inside the job spec is readable by anyone who can read Nomad, and it was never expanded anyway.

## How to change it without breaking it

- A CIDR change replaces the VPC. The two `/16`s must not overlap.
- Adding an Availability Zone means adding it to the variable and to the subnet lists together. The lists are positional.
- A new secret in user data is a bug. Pass an ARN, and grant that ARN on the role that should read it. Granting it on all three roles collapses the separation.
- Boundary controllers in us-west-2 require the west server role to gain the root and recovery keys, and they must keep using the reader only after a planned promotion. Do not start them against the reader.
- Renaming `local.cloudtrail_name` without the bucket policy, or the reverse, makes the trail unable to write. They are the same string so the policy can exist before the trail resource.
- Object lock cannot be turned on later. It replaces the bucket.
- ELB log buckets stay on SSE-S3.
- `bootstrap_expect` is 3 because there are 3 servers. Changing one without the other prevents the cluster from bootstrapping.
- Certificate names are in the server bootstrap. Changing `boundary_api_hostname` changes a SAN and rolls servers, which is what you want, and it requires the public DNS and the OIDC callback to move together.
- Bootstrap behavior is in the AMI. User data only selects ARNs and flags. A new script needs a new image, then a new AMI id in tfvars.

## Residual gaps

- No SOC 2 report, no HIPAA BAA, no PCI AOC. Security Hub standards may fail to subscribe if AWS has moved the ARN.
- Aurora `16.8` must be confirmed with `describe-db-engine-versions` in both Regions before apply. The pin is a choice, not a discovery.
- Vault is not replicated across Regions. A regional loss of us-east-1 is a restore from the raft snapshot, not a failover.
- Consul and Nomad ACLs are off until the printed procedure is followed. Turning them on earlier bricks the cluster.
- The Consul CA key is on the servers. An HSM or ACM Private CA is the upgrade, and it is a different bootstrap.
- RDS password rotation is not automated. A rotator that has not been rehearsed locks Boundary out of its database.
- Session recording in Boundary is not configured.
- The containerd driver zip is refused unless `NOMAD_DRIVER_SHA256` is set at pack time. That is intentional. The build does not download an unverified plugin.
- West raft snapshots are written to the us-east-1 bucket, because an SSE-KMS key must live in the bucket's Region. The west role can decrypt that key and can write only the `usw2/` prefix. It cannot read the east secret.
- Object lock is governance, not compliance.
- The first apply against an old state is destructive. There are no `moved` blocks. Take a state backup and apply this as a new state, or accept replacement.
- `terraform validate` checks the configuration. It does not prove the AWS account will accept every API call. The flow-log assume-role condition, the WAF log delivery policy, and the Security Hub ARNs are the ones most likely to need a one-line correction on the first apply.
