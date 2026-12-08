#!/bin/bash
# =============================================================================
# Client bootstrap
# =============================================================================
# Application and payment nodes share this script. NODE_CLASS selects the
# Nomad node class, and ENABLE_BOUNDARY_WORKER selects the ingress worker.
# Payment nodes set that flag to false and their instance role cannot decrypt
# the worker-auth key, so a tampered user-data flag still cannot register
# them as workers.
#
# Consul clients do not get the CA private key. auto_encrypt asks a server
# for a leaf certificate. The gossip key is still required; that is a Consul
# property, not something this script can remove.
#
# Image pull credentials are written into containerd here, from Secrets
# Manager. They are not placed in the Nomad job. A job spec is readable by
# anyone who can read Nomad, and the previous jobs interpolated a variable
# that Nomad never expands inside the driver block.

set -euo pipefail
umask 077

if [[ "$(id -u)" -ne 0 ]]; then
  echo "client-bootstrap must run as root" >&2
  exit 1
fi

# shellcheck disable=SC1091
source /etc/itachi/bootstrap.env

getent group itachi-tls >/dev/null || groupadd --system itachi-tls
for account in consul nomad boundary; do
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

install -d -m 0750 -o root -g itachi-tls /opt/consul/tls /etc/consul.d /etc/nomad.d /etc/boundary.d
install -d -m 0700 -o consul -g consul /opt/consul
install -d -m 0700 -o nomad -g nomad /opt/nomad/data

jq -r '.ca_cert' <<<"$SECRET_JSON" >/opt/consul/tls/ca.pem
GOSSIP="$(jq -r '.gossip' <<<"$SECRET_JSON")"
unset SECRET_JSON
chown root:itachi-tls /opt/consul/tls/ca.pem
chmod 0640 /opt/consul/tls/ca.pem

cat >/etc/consul.d/consul.hcl <<EOF
datacenter = "${DATACENTER}"
data_dir   = "/opt/consul"
encrypt    = "${GOSSIP}"
server     = false
retry_join = ["provider=aws region=${AWS_REGION} tag_key=ConsulAutoJoin tag_value=${CONSUL_JOIN_TAG}"]
bind_addr  = "${LOCAL_IP}"
client_addr = "127.0.0.1"
ports {
  http  = -1
  https = 8501
}
tls {
  defaults {
    verify_outgoing        = true
    verify_server_hostname = true
    ca_file = "/opt/consul/tls/ca.pem"
  }
}
auto_encrypt {
  tls = true
}
acl {
  enabled = false
}
EOF
chown root:consul /etc/consul.d/consul.hcl
chmod 0640 /etc/consul.d/consul.hcl

# Clients do not mint a certificate. Consul auto-encrypt writes a leaf after
# the agent starts; the copy loop at the bottom publishes it at the paths
# this file names. Nomad is started only after that copy.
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

server { enabled = false }

client {
  enabled    = true
  node_class = "${NODE_CLASS}"
  meta { node_class = "${NODE_CLASS}" }
  server_join {
    retry_join = ["provider=aws region=${AWS_REGION} tag_key=Role tag_value=server"]
  }
  host_volume "consul-ca" {
    path      = "/opt/consul/tls"
    read_only = true
  }
}

acl { enabled = false }

tls {
  http = true
  rpc  = true
  verify_server_hostname = true
  ca_file   = "/opt/consul/tls/ca.pem"
  cert_file = "/opt/consul/tls/auto-encrypt.pem"
  key_file  = "/opt/consul/tls/auto-encrypt-key.pem"
}

consul {
  address = "127.0.0.1:8501"
  ssl     = true
  ca_file = "/opt/consul/tls/ca.pem"
  cert_file = "/opt/consul/tls/auto-encrypt.pem"
  key_file  = "/opt/consul/tls/auto-encrypt-key.pem"
  client_service_name = "nomad-client"
  client_auto_join    = true
  auto_advertise      = true
}

plugin "containerd-driver" {
  config { enabled = true }
}
EOF
chown root:nomad /etc/nomad.d/nomad.hcl
chmod 0640 /etc/nomad.d/nomad.hcl

if [[ -n "${REGISTRY_SECRET_ARN}" ]]; then
  REG_JSON="$(aws secretsmanager get-secret-value \
    --region "$AWS_REGION" \
    --secret-id "$REGISTRY_SECRET_ARN" \
    --query SecretString --output text)"
  python3 - "$REG_JSON" <<'PY'
import json, sys, pathlib
secret = json.loads(sys.argv[1])
registry = secret.get("registry", "ghcr.io")
username = secret["username"]
password = secret["password"]
# containerd CRI auth. The Nomad driver reads this when the task has no auth block.
path = pathlib.Path("/etc/containerd/config.toml")
text = path.read_text() if path.exists() else ""
snippet = f"""

[plugins."io.containerd.grpc.v1.cri".registry.configs."{registry}".auth]
  username = "{username}"
  password = "{password}"
"""
if registry not in text:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text + snippet)
path.chmod(0o600)
PY
  unset REG_JSON
  systemctl restart containerd || true
fi

if [[ "${ENABLE_BOUNDARY_WORKER}" == "true" ]]; then
  cat >/etc/boundary.d/worker.hcl <<EOF
disable_mlock = true

worker {
  name = "ingress-${LOCAL_IP}"
  public_addr = "${LOCAL_IP}:9202"
  initial_upstreams = ["${BOUNDARY_CLUSTER_ADDR}"]
  tags {
    type = ["ingress"]
  }
}

listener "tcp" {
  purpose     = "proxy"
  address     = "${LOCAL_IP}:9202"
  tls_disable = true
}

kms "awskms" {
  purpose    = "worker-auth"
  region     = "${AWS_REGION}"
  kms_key_id = "${BOUNDARY_WORKER_KEY_ARN}"
}
EOF
  chown root:boundary /etc/boundary.d/worker.hcl
  chmod 0640 /etc/boundary.d/worker.hcl
  systemctl enable boundary
fi

systemctl enable consul nomad
systemctl restart consul

# Wait briefly for auto-encrypt to write a leaf, then point Nomad at it.
# Consul's default filenames live under the data dir.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if [[ -f /opt/consul/data/auto-encrypt/leaf.pem || -f /opt/consul/tls/auto-encrypt.pem ]]; then
    break
  fi
  sleep 3
done

# If Consul wrote the leaf under its data dir, publish the paths Nomad uses.
if [[ -f /opt/consul/data/auto-encrypt/leaf.pem ]]; then
  install -m 0640 -o root -g itachi-tls /opt/consul/data/auto-encrypt/leaf.pem /opt/consul/tls/auto-encrypt.pem
  install -m 0640 -o root -g itachi-tls /opt/consul/data/auto-encrypt/leaf.key /opt/consul/tls/auto-encrypt-key.pem
fi

systemctl restart nomad || true
if [[ "${ENABLE_BOUNDARY_WORKER}" == "true" ]]; then
  systemctl restart boundary || true
fi
