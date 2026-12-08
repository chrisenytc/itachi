# Izanami

Terraform for the Enytc production platform. Two Regions, us-east-1 and us-west-2. The application edge is an internet-facing load balancer with a web application firewall. The control plane is Consul, Vault, Nomad, and Boundary on a fixed three nodes per Region.

This repository does not certify SOC 2, HIPAA, or PCI DSS. The report in [docs/AUDIT_REPORT.md](docs/AUDIT_REPORT.md) lists the technical controls and the gaps that an audit would still have to cover. Do not describe the stack as active-active. Aurora is a writer plus a reader. Vault is one raft cluster per Region. Boundary controllers run only in us-east-1.

## What talks to what

```text
Internet
  -> proxy (Cloudflare, not managed here)
    -> ALB :443, TLS terminated, WAF attached
      -> Traefik on app nodes, HTTP :8080, health :8082

Operators
  -> Boundary NLB :9202 (ingress workers on app nodes)
  -> Boundary NLB :9200 (controllers, us-east-1 only)

Workers in both Regions
  -> boundary-cluster.enytc.network:9201
    -> internal NLB in us-east-1
      -> controllers, which are the only thing that dials Aurora
```

Private traffic between the Regions goes over a Transit Gateway and is limited to the two VPC CIDRs, 10.0.0.0/16 and 10.1.0.0/16. NAT gateways are one per Availability Zone. There are three zones in each Region so a three-node raft group can place one voter in each.

Payment workloads run on their own Auto Scaling group. They are not registered with the public load balancer and they do not run a Boundary worker.

## Apply order

1. Create the state bucket by hand. Versioning on, public access blocked, customer-managed key. Copy `backend.hcl.sample` to `backend.hcl`.
2. Build AMIs with `packer/hashistack.pkr.hcl`. Pass `ssh_cidr`. The client build also needs `NOMAD_DRIVER_SHA256`. The AMIs are built in us-east-1.
3. Copy `terraform.tfvars.sample` and set the AMI ids and the ACM certificate ARNs. Confirm Aurora engine `16.8` is offered in both Regions.
4. `terraform init -backend-config=backend.hcl` and apply the platform. An existing state from the previous layout cannot be adopted. This is a new graph. Do not apply it over the old state.
5. `scripts/seed-secrets.sh`. Nodes fail closed until this has run.
6. On one us-east-1 server: `vault operator init` and `boundary database init`. Store the output somewhere that is not this repository and not user data.
7. Apply `control-plane/` after those commands have succeeded. CI validates that directory and does not apply it.

`scripts/bootstrap-acls.sh` prints the later ACL procedure. It does not enable ACLs. Enabling them at boot, before a token exists, splits the cluster.

## Layout

| Path | What it is |
| --- | --- |
| `modules/network` | One Region: subnets, NAT per zone, endpoints, NACLs, flow logs |
| `modules/security` | Security groups for that Region |
| `modules/compute` | One Auto Scaling group |
| `modules/edge` | ALB, WAF, Boundary load balancers |
| `modules/kms`, `modules/s3_bucket` | Key and bucket defaults |
| `control-plane/` | Vault policies, Consul intentions, Boundary grants. Own state |
| `scripts/` | Bootstrap and secret seeding. Bootstrap behavior changes require a new AMI |
| `jobs/` | Nomad jobs. `autoscaler.nomad.hcl` is a note, not a job |
| `docs/AUDIT_REPORT.md` | What changed, and why |

User data contains ARNs. It does not contain passwords. The RDS master password is created by RDS in Secrets Manager.

## Operator access

`make ssh` and `make uis` read target ids from the control-plane state. Authenticate to Boundary first. The internal UI listens on port 8088.
