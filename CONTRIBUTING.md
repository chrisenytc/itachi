# Contributing

Itachi is an opinionated reference. Changes are welcome when they keep the platform bootable, the blast radius small, and the comments honest about what the code does not certify.

By contributing, you agree that your contributions are licensed under the [MIT license](LICENSE) that covers this repository. There is no separate contributor license agreement.

## Before you open a pull request

- Read the header comment of every file you touch. Those comments are constraints. A cleanup that deletes them removes the reason the resource looks the way it does.
- Read [AGENTS.md](AGENTS.md) if you are changing Terraform, Packer, or the bootstrap scripts. The failure modes are not obvious from a plan diff.
- Do not include `backend.hcl`, `*.tfvars`, `*.tfstate`, `*.pem`, or secret values. `.gitignore` covers them. A sample file with `REPLACE` placeholders is the right shape.
- Do not present the stack as active-active, or as a completed SOC 2, HIPAA, or PCI DSS program. [docs/AUDIT_REPORT.md](docs/AUDIT_REPORT.md) is the place to record a control and its gap.

## What a change should contain

One concern per pull request. A security-group fix bundled with a job-spec rewrite cannot be reviewed, and a revert takes both.

Explain why in the pull request. "Harden X" is not a why. The useful sentence is the failure you are preventing, and what you refused to do because it would break raft, the state bucket, or the CI role.

If you change a default that costs money or replaces a VPC, say so in the pull request. CIDR changes replace the VPC. Object lock cannot be enabled on an existing bucket. A new bootstrap script requires a new AMI.

## Checks

Run these locally. CI runs the same ones without a backend.

```bash
terraform fmt -recursive
terraform fmt -check -recursive
terraform init -backend=false -input=false && terraform validate
terraform -chdir=control-plane init -backend=false -input=false
terraform -chdir=control-plane validate
```

`terraform validate` does not prove AWS will accept the API call. Security Hub standard ARNs, the WAF log delivery policy, and the flow-log assume-role condition are the usual first-apply corrections. If you change them, say what error you hit.

Do not apply against a production account from a pull request. The workflow applies on `main` only, in the same job as the plan, and only when `TF_APPLY` is `true`.

## Reporting issues

Use the bug and change-proposal templates. A bug report needs the Terraform and provider versions, the file you believe is wrong, and what AWS actually did. A change proposal needs the constraint it preserves. Proposals that widen ingress to `0.0.0.0/0`, share one instance role, or enable Consul ACLs at boot will be closed with a pointer at the file header.

Security issues go through [SECURITY.md](SECURITY.md), not a public issue.

## Conduct

[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) applies to issues, pull requests, and any other space maintained with this project.
