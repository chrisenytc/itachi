# Security

## Report a vulnerability

Use GitHub private vulnerability reporting on this repository. Do not open a public issue for a vulnerability, and do not paste a live account id, a state file, a CA key, or a Vault recovery key into the report.

Include the file and the version you tested (`terraform version`, the AWS provider pin in `versions.tf`), and a description of what an attacker who already has a foothold can do. Maintainers listed in [MAINTAINERS.md](MAINTAINERS.md) acknowledge reports. This project does not run a paid bounty.

## Scope

In scope: the Terraform in this repository, the Packer templates, the bootstrap scripts, the Nomad jobs, and the GitHub workflow. A bug is in scope when the code does something other than what its header and [docs/AUDIT_REPORT.md](docs/AUDIT_REPORT.md) say it does, and that gap is exploitable.

Out of scope, because they are documented properties of this reference rather than defects:

- Consul and Nomad ACLs are off until the procedure in `scripts/bootstrap-acls.sh` is followed on a healthy cluster.
- Object lock is governance mode, not compliance mode.
- Vault OSS does not replicate across Regions. Loss of `us-east-1` is a restore from the raft snapshot.
- The Consul CA private key is on the three servers.
- The repository does not produce a SOC 2 report, a HIPAA BAA, or a PCI attestation.
- A public proxy, public DNS, and the human identity provider are outside this repository. Misconfiguring `edge_ingress_cidrs` as `0.0.0.0/0` is refused by `checks.tf` unless `allow_unrestricted_ingress` is set. Setting that flag is an operator decision.

## Supported line

`main`, Terraform `1.17.x`, AWS provider `6.75.x`. Older trees are not patched.

## Secrets

Do not commit `backend.hcl`, tfvars, state, or PEM material. User data carries ARNs. If a secret reaches a commit, rotate it. Rewriting git history does not rotate the credential.
