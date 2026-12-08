## Why

What fails if this stays as it is? Link an issue when there is one.

## What changed

- 

## Risk

- [ ] Replaces a VPC, a launch template, or a bucket (say which).
- [ ] Needs a new AMI before it does anything.
- [ ] Touches instance roles, security groups, NACLs, or `0.0.0.0/0`.
- [ ] Touches `control-plane/` (CI validates it and does not apply it).
- [ ] None of the above.

## Checks

- [ ] `terraform fmt -recursive`
- [ ] `terraform validate` at the root and in `control-plane/`, with `-backend=false`
- [ ] No `backend.hcl`, tfvars, state, or PEM material in the diff
- [ ] File headers still explain the constraint, if the constraint changed
