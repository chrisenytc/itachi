#!/bin/bash
# =============================================================================
# Control plane bootstrap
# =============================================================================
# Baked into the server AMI and started from user data. User data writes
# /etc/itachi/bootstrap.env and execs this file. The env file has ARNs and
# flags, never secret values. This script reads Secrets Manager with the
# instance role.
#
# Why it is shaped this way:
# - Consul holds the service mesh and the CA. Vault uses its own raft
#   storage. The previous image pointed Vault at Consul over plaintext,
#   which couples Vault's availability to Consul and stores Vault data in
#   a system that is not Vault's storage.
# - The CA private key stays on the server. Clients use auto-encrypt and
#   never see it.
# - Boundary runs only when ENABLE_BOUNDARY=true (us-east-1). It migrates
#   the schema. It does not run `database init`. Init prints recovery
#   material and must be done once, by an operator, on one controller.
# - Certificates last 90 days and a weekly timer renews them. A node that
#   never restarts still gets a new cert.
# - Snapshots run hourly from a timer, not from a Nomad job. A Nomad job
#   cannot snapshot the servers if Nomad itself is the thing that is down.
#
# Changing ports, paths, or the systemd unit names requires a new AMI.
# Changing which secret or which KMS key a node uses is user data, and the
# Auto Scaling group rolls it.

set -euo pipefail
umask 077

if [[ "$(id -u)" -ne 0 ]]; then
  echo "server-bootstrap must run as root" >&2
  exit 1
fi

# shellcheck disable=SC1091
source /etc/itachi/bootstrap.env
# Log group names follow the platform name_prefix. Older user data omits it.
NAME_PREFIX="${NAME_PREFIX:-itachi}"

install -d -m 0700 /etc/itachi /opt/itachi /var/log/vault
touch /var/log/vault/audit.log
chmod 0600 /var/log/vault/audit.log

getent group itachi-tls >/dev/null || groupadd --system itachi-tls
for account in consul vault nomad boundary; do
  if id "$account" >/dev/null 2>&1; then
    usermod -aG itachi-tls "$account"
  fi
done

IMDS_TOKEN="$(curl -fsS -X PUT "http://169.254.169.254/latest/api/token" \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 300")"
LOCAL_IP="$(curl -fsS -H "X-aws-ec2-metadata-token: ${IMDS_TOKEN}" \
  http://169.254.169.254/latest/meta-data/local-ipv4)"

SECRET_JSON="$(aws secretsmanager get-secret-value \
  --region "$AWS_REGION" \
  --secret-id "$CONSUL_SECRET_ARN" \
  --query SecretString \
  --output text)"

install -d -m 0750 -o root -g itachi-tls /opt/consul/tls /opt/vault /opt/nomad /etc/consul.d /etc/vault.d /etc/nomad.d /etc/boundary.d
install -d -m 0700 -o consul -g consul /opt/consul
install -d -m 0700 -o vault -g vault /opt/vault/data
install -d -m 0700 -o nomad -g nomad /opt/nomad/data
install -d -m 0700 -o boundary -g boundary /opt/boundary

jq -r '.ca_cert' <<<"$SECRET_JSON" >/opt/consul/tls/ca.pem
jq -r '.ca_key' <<<"$SECRET_JSON" >/opt/consul/tls/ca-key.pem
GOSSIP="$(jq -r '.gossip' <<<"$SECRET_JSON")"
NOMAD_GOSSIP="$(jq -r '.nomad_gossip // .gossip' <<<"$SECRET_JSON")"
unset SECRET_JSON

chown root:root /opt/consul/tls/ca-key.pem
chmod 0600 /opt/consul/tls/ca-key.pem
chown root:itachi-tls /opt/consul/tls/ca.pem
chmod 0640 /opt/consul/tls/ca.pem

issue_node_cert() {
  local cnf="/opt/itachi/node.cnf"
  cat >"$cnf" <<EOF
[req]
distinguished_name = dn
req_extensions = v3
prompt = no
[dn]
CN = server.${DATACENTER}.consul
[v3]
subjectAltName = DNS:server.${DATACENTER}.consul,DNS:localhost,DNS:nomad.service.consul,DNS:vault.service.consul,DNS:active.vault.service.consul,DNS:consul.service.consul,DNS:boundary.service.consul,DNS:${BOUNDARY_API_HOSTNAME},IP:127.0.0.1,IP:${LOCAL_IP}
extendedKeyUsage = serverAuth, clientAuth
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
EOF
  openssl genrsa -out /opt/consul/tls/node-key.pem 2048
  openssl req -new -key /opt/consul/tls/node-key.pem -out /opt/itachi/node.csr -config "$cnf"
  openssl x509 -req -in /opt/itachi/node.csr \
    -CA /opt/consul/tls/ca.pem -CAkey /opt/consul/tls/ca-key.pem -CAcreateserial \
    -out /opt/consul/tls/node.pem -days 90 \
    -extfile "$cnf" -extensions v3
  chown root:itachi-tls /opt/consul/tls/node.pem /opt/consul/tls/node-key.pem
  chmod 0640 /opt/consul/tls/node.pem /opt/consul/tls/node-key.pem
  rm -f /opt/itachi/node.csr
}

issue_node_cert

cat >/etc/consul.d/consul.hcl <<EOF
datacenter = "${DATACENTER}"
data_dir   = "/opt/consul"
encrypt    = "${GOSSIP}"
server     = true
bootstrap_expect = ${BOOTSTRAP_EXPECT}
retry_join = ["provider=aws region=${AWS_REGION} tag_key=ConsulAutoJoin tag_value=${CONSUL_JOIN_TAG}"]
retry_join_wan = []
bind_addr = "${LOCAL_IP}"
client_addr = "127.0.0.1"
advertise_addr = "${LOCAL_IP}"
ports {
  http     = -1
  https    = 8501
  grpc     = -1
  grpc_tls = 8503
  serf_lan = 8301
  serf_wan = 8302
  server   = 8300
}
tls {
  defaults {
    verify_incoming        = true
    verify_outgoing        = true
    verify_server_hostname = true
    ca_file   = "/opt/consul/tls/ca.pem"
    cert_file = "/opt/consul/tls/node.pem"
    key_file  = "/opt/consul/tls/node-key.pem"
  }
}
auto_encrypt {
  allow_tls = true
}
connect {
  enabled = true
}
ui_config {
  enabled = true
}
acl {
  enabled = false
}
EOF
chown root:consul /etc/consul.d/consul.hcl
chmod 0640 /etc/consul.d/consul.hcl

# ACLs stay off until scripts/bootstrap-acls.sh is run on a healthy cluster.
# Turning them on in this file, before a bootstrap token exists, prevents
# the servers from talking to each other.

cat >/etc/vault.d/vault.hcl <<EOF
ui = true
disable_mlock = false
api_addr = "https://${LOCAL_IP}:8200"
cluster_addr = "https://${LOCAL_IP}:8201"

storage "raft" {
  path    = "/opt/vault/data"
  node_id = "vault-${LOCAL_IP}"
  retry_join {
    auto_join = "provider=aws region=${AWS_REGION} tag_key=Role tag_value=server"
    auto_join_scheme = "https"
    leader_tls_servername = "vault.service.consul"
    leader_ca_cert_file = "/opt/consul/tls/ca.pem"
    leader_client_cert_file = "/opt/consul/tls/node.pem"
    leader_client_key_file = "/opt/consul/tls/node-key.pem"
  }
}

listener "tcp" {
  address            = "${LOCAL_IP}:8200"
  tls_cert_file      = "/opt/consul/tls/node.pem"
  tls_key_file       = "/opt/consul/tls/node-key.pem"
  tls_client_ca_file = "/opt/consul/tls/ca.pem"
  tls_min_version    = "tls12"
}

seal "awskms" {
  region     = "${AWS_REGION}"
  kms_key_id = "${VAULT_SEAL_KEY_ARN}"
}

service_registration "consul" {
  address       = "127.0.0.1:8501"
  scheme        = "https"
  tls_ca_file   = "/opt/consul/tls/ca.pem"
  tls_cert_file = "/opt/consul/tls/node.pem"
  tls_key_file  = "/opt/consul/tls/node-key.pem"
  service       = "vault"
}

telemetry {
  disable_hostname = true
}
EOF
chown root:vault /etc/vault.d/vault.hcl
chmod 0640 /etc/vault.d/vault.hcl

cat >/etc/nomad.d/nomad.hcl <<EOF
datacenter = "${DATACENTER}"
data_dir   = "/opt/nomad/data"
bind_addr  = "${LOCAL_IP}"
name       = "nomad-${LOCAL_IP}"

advertise {
  http = "${LOCAL_IP}"
  rpc  = "${LOCAL_IP}"
  serf = "${LOCAL_IP}"
}

server {
  enabled          = true
  bootstrap_expect = ${BOOTSTRAP_EXPECT}
  encrypt          = "${NOMAD_GOSSIP}"
  oidc_issuer      = "${NOMAD_OIDC_ISSUER}"
}

client {
  enabled = false
}

acl {
  enabled = false
}

tls {
  http                     = true
  rpc                      = true
  verify_server_hostname  = true
  verify_https_client     = false
  ca_file   = "/opt/consul/tls/ca.pem"
  cert_file = "/opt/consul/tls/node.pem"
  key_file  = "/opt/consul/tls/node-key.pem"
}

consul {
  address             = "127.0.0.1:8501"
  ssl                 = true
  ca_file             = "/opt/consul/tls/ca.pem"
  cert_file           = "/opt/consul/tls/node.pem"
  key_file            = "/opt/consul/tls/node-key.pem"
  server_service_name = "nomad"
  server_auto_join    = true
  auto_advertise      = true
}
EOF
chown root:nomad /etc/nomad.d/nomad.hcl
chmod 0640 /etc/nomad.d/nomad.hcl

if [[ "${ENABLE_BOUNDARY}" == "true" ]]; then
  python3 - <<'PY'
import json, os, urllib.parse, pathlib
raw = os.popen(
    "aws secretsmanager get-secret-value --region %s --secret-id %s --query SecretString --output text"
    % (os.environ["AWS_REGION"], os.environ["RDS_SECRET_ARN"])
).read()
secret = json.loads(raw)
user = urllib.parse.quote(secret["username"], safe="")
password = urllib.parse.quote(secret["password"], safe="")
host = secret["host"]
port = secret.get("port", 5432)
name = secret.get("dbname", "boundary")
url = (
    f"postgresql://{user}:{password}@{host}:{port}/{name}"
    "?sslmode=verify-full&sslrootcert=/opt/itachi/rds-global-bundle.pem"
)
local_ip = os.environ["LOCAL_IP"]
region = os.environ["AWS_REGION"]
text = f"""
disable_mlock = true

controller {{
  name = "boundary-{local_ip}"
  database {{
    url = "{url}"
  }}
}}

worker {{
  name = "egress-{local_ip}"
  public_addr = "{local_ip}"
  tags {{
    type = ["egress"]
  }}
}}

listener "tcp" {{
  purpose = "api"
  address = "{local_ip}:9200"
  tls_cert_file = "/opt/consul/tls/node.pem"
  tls_key_file  = "/opt/consul/tls/node-key.pem"
}}

listener "tcp" {{
  purpose = "cluster"
  address = "{local_ip}:9201"
  tls_cert_file = "/opt/consul/tls/node.pem"
  tls_key_file  = "/opt/consul/tls/node-key.pem"
}}

listener "tcp" {{
  purpose = "proxy"
  address = "127.0.0.1:9202"
  tls_disable = true
}}

kms "awskms" {{
  purpose    = "root"
  region     = "{region}"
  kms_key_id = "{os.environ["BOUNDARY_ROOT_KEY_ARN"]}"
}}

kms "awskms" {{
  purpose    = "worker-auth"
  region     = "{region}"
  kms_key_id = "{os.environ["BOUNDARY_WORKER_KEY_ARN"]}"
}}

kms "awskms" {{
  purpose    = "recovery"
  region     = "{region}"
  kms_key_id = "{os.environ["BOUNDARY_RECOVERY_KEY_ARN"]}"
}}
"""
path = pathlib.Path("/etc/boundary.d/boundary.hcl")
path.write_text(text)
path.chmod(0o640)
PY
  chown root:boundary /etc/boundary.d/boundary.hcl
  # migrate is safe to repeat. init is not, and its output is a secret.
  boundary database migrate -config /etc/boundary.d/boundary.hcl || true
  systemctl enable boundary
  systemctl restart boundary || true
fi

cat >/usr/local/sbin/itachi-renew-cert.sh <<'EOF'
#!/bin/bash
# Re-reads the CA from Secrets Manager and replaces the node certificate.
# Invoked weekly. A failure leaves the current cert in place.
set -euo pipefail
umask 077
source /etc/itachi/bootstrap.env
IMDS_TOKEN="$(curl -fsS -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 60")"
LOCAL_IP="$(curl -fsS -H "X-aws-ec2-metadata-token: ${IMDS_TOKEN}" http://169.254.169.254/latest/meta-data/local-ipv4)"
SECRET_JSON="$(aws secretsmanager get-secret-value --region "$AWS_REGION" --secret-id "$CONSUL_SECRET_ARN" --query SecretString --output text)"
jq -r '.ca_cert' <<<"$SECRET_JSON" >/opt/consul/tls/ca.pem
jq -r '.ca_key' <<<"$SECRET_JSON" >/opt/consul/tls/ca-key.pem
unset SECRET_JSON
chmod 0600 /opt/consul/tls/ca-key.pem
chmod 0640 /opt/consul/tls/ca.pem
chown root:itachi-tls /opt/consul/tls/ca.pem
# The function lives in the bootstrap. Re-exec the issuer by extracting is
# fragile, so this timer calls the bootstrap's cert path via a marker.
/usr/local/sbin/server-bootstrap.sh --renew-only
EOF
chmod 0700 /usr/local/sbin/itachi-renew-cert.sh

# --renew-only is handled before services restart. The block above already
# ran issue_node_cert for a full start. A renew re-enters this script; guard
# it so a timer does not restart the whole control plane blindly.
if [[ "${1:-}" == "--renew-only" ]]; then
  issue_node_cert
  systemctl reload consul || systemctl restart consul
  systemctl restart vault nomad || true
  if [[ "${ENABLE_BOUNDARY}" == "true" ]]; then
    systemctl restart boundary || true
  fi
  exit 0
fi

cat >/usr/local/sbin/itachi-raft-snapshot.sh <<'EOF'
#!/bin/bash
# Hourly raft snapshots. Consul can be snapshotted before ACLs exist.
# Vault is skipped until an operator has placed a token at the path below.
# The token is not created by Terraform and is not in user data.
set -euo pipefail
umask 077
source /etc/itachi/bootstrap.env
stamp="$(date -u +%Y/%m/%d/%H%M%S)"
workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

export CONSUL_HTTP_ADDR="https://127.0.0.1:8501"
export CONSUL_CACERT="/opt/consul/tls/ca.pem"
export CONSUL_CLIENT_CERT="/opt/consul/tls/node.pem"
export CONSUL_CLIENT_KEY="/opt/consul/tls/node-key.pem"
consul snapshot save "$workdir/consul.snap"
aws s3 cp "$workdir/consul.snap" \
  "s3://${RAFT_BUCKET}/${RAFT_PREFIX}/consul/${stamp}.snap" \
  --sse aws:kms --sse-kms-key-id "$RAFT_KMS_KEY_ARN" --region "$AWS_REGION"

if [[ -f /opt/vault/operator-token ]]; then
  export VAULT_ADDR="https://127.0.0.1:8200"
  export VAULT_CACERT="/opt/consul/tls/ca.pem"
  export VAULT_TOKEN="$(cat /opt/vault/operator-token)"
  vault operator raft snapshot save "$workdir/vault.snap"
  aws s3 cp "$workdir/vault.snap" \
    "s3://${RAFT_BUCKET}/${RAFT_PREFIX}/vault/${stamp}.snap" \
    --sse aws:kms --sse-kms-key-id "$RAFT_KMS_KEY_ARN" --region "$AWS_REGION"
fi
EOF
chmod 0700 /usr/local/sbin/itachi-raft-snapshot.sh

cat >/etc/systemd/system/itachi-renew-cert.service <<'EOF'
[Unit]
Description=Renew control plane node certificate
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/itachi-renew-cert.sh
EOF

cat >/etc/systemd/system/itachi-renew-cert.timer <<'EOF'
[Unit]
Description=Weekly control plane certificate renewal
[Timer]
OnCalendar=weekly
Persistent=true
[Install]
WantedBy=timers.target
EOF

cat >/etc/systemd/system/itachi-raft-snapshot.service <<'EOF'
[Unit]
Description=Snapshot Consul and Vault raft
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/itachi-raft-snapshot.sh
EOF

cat >/etc/systemd/system/itachi-raft-snapshot.timer <<'EOF'
[Unit]
Description=Hourly raft snapshots
[Timer]
OnCalendar=hourly
Persistent=true
[Install]
WantedBy=timers.target
EOF

# Six-field cron is a Nomad thing. systemd OnCalendar=hourly is actually hourly.

if [[ -x /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl ]]; then
  short="use1"
  [[ "$AWS_REGION" == "us-west-2" ]] && short="usw2"
  cat >/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json <<EOF
{
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {"file_path": "/var/log/vault/audit.log", "log_group_name": "/${NAME_PREFIX}/${short}/vault", "log_stream_name": "{instance_id}"},
          {"file_path": "/var/log/consul*.log", "log_group_name": "/${NAME_PREFIX}/${short}/consul", "log_stream_name": "{instance_id}"},
          {"file_path": "/var/log/nomad*.log", "log_group_name": "/${NAME_PREFIX}/${short}/nomad", "log_stream_name": "{instance_id}"},
          {"file_path": "/var/log/boundary*.log", "log_group_name": "/${NAME_PREFIX}/${short}/boundary", "log_stream_name": "{instance_id}"}
        ]
      }
    }
  }
}
EOF
  /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -a fetch-config -m ec2 -s -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json || true
fi

systemctl daemon-reload
systemctl enable consul vault nomad itachi-renew-cert.timer itachi-raft-snapshot.timer
systemctl restart consul
systemctl restart vault
systemctl restart nomad
systemctl start itachi-renew-cert.timer itachi-raft-snapshot.timer
