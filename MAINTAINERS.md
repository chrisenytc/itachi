# Maintainers

Itachi is maintained as a reference implementation. Review is required on `main`. CODEOWNERS requests it; branch protection is what enforces it, and that setting lives in the GitHub repository, not in git.

## Current maintainers

| Maintainer | Scope |
| --- | --- |
| [Christopher Enytc](https://github.com/chrisenytc) (`@chrisenytc`) | Platform, control plane, images, release docs |

The repository remote is [github.com/chrisenytc/itachi](https://github.com/chrisenytc/itachi).

Replace the handle in [.github/CODEOWNERS](.github/CODEOWNERS) when a team owns review. A personal handle is the initial owner so pull requests have a reviewer on day one.

## What maintainers do

- Review pull requests against the constraints in [AGENTS.md](AGENTS.md) and the file headers. A green `terraform validate` is not approval.
- Keep [docs/AUDIT_REPORT.md](docs/AUDIT_REPORT.md) accurate when a control changes. Silent drift between the code and that report is how the next reader certifies a fiction.
- Decide when `TF_APPLY` may be true on a deployment that tracks this tree. That variable is per GitHub repository. It is not in this git history.
- Acknowledge vulnerability reports filed through [SECURITY.md](SECURITY.md).

Maintainers may reject changes that widen ingress, share instance roles, put secret values in Terraform state, scale the raft group, or enable ACLs at boot. Those are not style nits.

## Becoming a maintainer

Sustained review of other people's changes, not a single pull request. A maintainer nominates, another maintainer seconds, and the CODEOWNERS file is updated in the same pull request. Maintainers who step down stay in the git history and come off CODEOWNERS.

## Decisions

Small changes proceed by pull request review. A change to the Region pair, the CIDRs, the raft size, the license, or the threat model in the audit report needs an issue first, so the discussion is not buried in a diff. The default answer to "can this be one shared role" and "can the servers autoscale" is no, and the reason is already in `iam.tf` and `compute.tf`.
