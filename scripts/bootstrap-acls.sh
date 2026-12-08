#!/bin/bash
# =============================================================================
# Day-2 ACL bootstrap
# =============================================================================
# Consul and Nomad boot with ACLs disabled. Enabling ACLs in user data, before
# a bootstrap token exists, makes the servers refuse each other and the
# cluster never forms. This script is the later step.
#
# It prints the procedure and stops. Set APPLY=1 only after three servers
# are healthy and you are on one of them. The bootstrap token is printed
# once. Put it in your password manager. It is not written to Secrets
# Manager by this script, because this script has no opinion about which
# human store you use, and echoing it into CloudWatch would defeat the point.

set -euo pipefail

cat <<'EOF'
Order of operations, on one server, after consul operator raft list-peers
shows three voters:

1. Add this to /etc/consul.d/acl.hcl and the same file on the other servers,
   then restart Consul one node at a time:

     acl {
       enabled        = true
       default_policy = "deny"
       enable_token_persistence = true
     }

2. On the last server you restart:

     consul acl bootstrap

   Store the SecretID. That is the management token.

3. Create a node policy and a token, and distribute tokens to clients out
   of band (not in this repository). Until clients have tokens, they cannot
   join an ACL-enabled cluster. Do the servers first and keep a management
   token somewhere that is not the AMI.

4. Repeat the idea for Nomad only after Consul ACLs are stable. Nomad ACL
   bootstrap is `nomad acl bootstrap`. Vault has its own `vault operator init`,
   which is also manual and is not this script. Vault init prints recovery
   keys. Those keys must not be stored in Terraform state or in user data.

Boundary, separately, on one controller, once:

  boundary database init -config /etc/boundary.d/boundary.hcl

That command prints the initial auth method password. Store it, then apply
the control-plane stack.
EOF

if [[ "${APPLY:-}" != "1" ]]; then
  echo
  echo "No changes made. Re-read the procedure. APPLY=1 is intentionally not implemented: restarting the cluster into ACL deny mode from a laptop is how the control plane gets locked out."
  exit 0
fi

echo "APPLY=1 is refused. Follow the printed procedure on a server." >&2
exit 1
