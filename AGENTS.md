# Agents

Guidance for coding agents working in this repository. Human contributors follow the same constraints. [CONTRIBUTING.md](CONTRIBUTING.md) is the process. This file is the technical contract.

Read the header of a file before editing it. The comments record failures that already happened: a NACL that dropped NAT replies, a shared IAM role, a raft group with a moving size, user data that contained a database password, an ELB log bucket with a customer-managed key that silently stopped logging.

## What this repository is

A two-Region AWS platform (`us-east-1`, `us-west-2`) for Consul, Vault, Nomad, and Boundary, plus the network, keys, and account guardrails around them. The platform root and `control-plane/` are separate states. CI validates both. CI applies only the platform root, on `main`, in the same job as the plan, and only when `TF_APPLY` is true.

Do not describe the result as active-active. Aurora is a writer in `us-east-1` and a reader in `us-west-2`. Vault is one raft cluster per Region. Boundary controllers run only in `us-east-1`. Do not describe it as a finished SOC 2, HIPAA, or PCI DSS attestation. [docs/AUDIT_REPORT.md](docs/AUDIT_REPORT.md) is the gap list. Update that file when you change a control.

## Hard constraints

- Servers stay at 3. `min_size`, `max_size`, `desired_capacity`, and `bootstrap_expect` move together or not at all. CPU scaling on servers stays off.
- `manage_organization` stays false unless the operator is applying in the management account on purpose. Never flip it to make a plan succeed in a member account.
- No secret values in Terraform, user data, tfvars, GitHub Actions, or Nomad driver blocks. Pass an ARN. Grant that ARN on the one role that should read it.
- The EC2 assume-role policy keeps `aws:SourceAccount` and does not gain `aws:SourceArn`. The instance ARN does not exist when the role is assumed.
- Six instance roles stay separate. Payment roles do not receive the Boundary worker-auth key. West server roles do not receive Boundary root or recovery keys.
- Vault uses integrated raft and a per-Region seal key. Those seal keys are not multi-Region replicas. Boundary worker, root, and recovery keys are multi-Region. Do not point Vault at Consul.
- Consul and Nomad ACLs stay off in the AMI and in user data. `scripts/bootstrap-acls.sh` prints the later procedure and must keep refusing to perform it.
- Private NACL ingress allows ephemeral return traffic. Least privilege stays in security groups.
- The Transit Gateway routes the two VPC CIDRs only. No default route.
- `0.0.0.0/0` and `::/0` stay refused unless `allow_unrestricted_ingress` is explicitly set. Do not set it as part of a fix.
- ELB access-log buckets stay on SSE-S3. Other buckets use a regional customer-managed key.
- S3 replication does not copy delete markers, and KMS replicas keep `replica_kms_key_id`.
- The state bucket name must not start with `name_prefix` followed by a hyphen (default `itachi-`). Do not add object lock to a state bucket.
- Object lock cannot be turned on later without replacing the bucket. Do not "fix" governance mode into compliance mode. Setting `changeable_for_days` on the backup vault lock starts a clock that ends in a lock root cannot remove.
- AMI ids passed in variables are `us-east-1` ids. The west copy is `aws_ami_copy`.
- Bootstrap script changes require a new Packer image. Say so in the pull request. Do not assume user data can grow new behavior.
- `control-plane/` is not applied by CI. Do not add an apply step for it.
- A new Nomad job needs its own Vault policy and JWT role bound to that job id. Do not attach an existing job's policy.
- `log_statement` on Aurora stays `ddl`.
- `modules/edge` stays a module with an explicit provider. A `for_each` over Regions cannot select `aws.west`.
- Subnet lists in `locals.tf` are positional with the AZ variables. Do not replace them with a sorted data source.
- `local.cloudtrail_name` and the trail bucket policy are the same string. Rename both.
- Do not commit `backend.hcl`, `*.tfvars`, state, or `*.pem`.

## How to change code

1. Match the comment style already in the file: why the resource is shaped this way, including the alternative that was rejected.
2. Run `terraform fmt -recursive`.
3. `terraform init -backend=false && terraform validate` at the root and in `control-plane/`.
4. If the change replaces a VPC, a bucket with object lock, or the server launch template, write that in the pull request.
5. Do not apply.

## Docs

[README.md](README.md) explains the running system. [docs/AWS_ACCOUNT.md](docs/AWS_ACCOUNT.md) is the manual account work. If you add a resource operators must create by hand first, add it there, including what singleton it will collide with. Keep the README's bring-up order in sync.
