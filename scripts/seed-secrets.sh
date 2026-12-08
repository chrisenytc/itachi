#!/bin/bash
# =============================================================================
# Seed Consul material
# =============================================================================
# Run once, after the platform apply, from a workstation that can call
# secretsmanager:PutSecretValue. Terraform created the secret containers and
# deliberately did not write a version. A version written by Terraform is
# stored in the state file.
#
# The server secret holds the gossip keys and the CA private key. The client
# secret holds the gossip key and the CA certificate only. Do not "simplify"
# this back into one secret: the client instance role can read the client
# secret, and that role is on every application node.
#
# Re-running this script creates a new version and rotates the CA. Existing
# nodes keep the old CA until they renew. Plan a roll after a rotation.
#
# NAME_PREFIX must match the platform name_prefix. The default is itachi.

set -euo pipefail
umask 077

REGION="${AWS_REGION:-us-east-1}"
PREFIX="${NAME_PREFIX:-itachi}"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

GOSSIP="$(openssl rand -base64 32)"
NOMAD_GOSSIP="$(openssl rand -base64 32)"

openssl req -x509 -newkey rsa:4096 -nodes \
  -keyout "$WORKDIR/ca-key.pem" \
  -out "$WORKDIR/ca.pem" \
  -days 3650 \
  -subj "/CN=${PREFIX}-consul-ca"

jq -n \
  --arg gossip "$GOSSIP" \
  --arg nomad "$NOMAD_GOSSIP" \
  --rawfile ca "$WORKDIR/ca.pem" \
  --rawfile key "$WORKDIR/ca-key.pem" \
  '{gossip: $gossip, nomad_gossip: $nomad, ca_cert: $ca, ca_key: $key}' \
  >"$WORKDIR/server.json"

jq -n \
  --arg gossip "$GOSSIP" \
  --rawfile ca "$WORKDIR/ca.pem" \
  '{gossip: $gossip, ca_cert: $ca}' \
  >"$WORKDIR/client.json"

aws secretsmanager put-secret-value \
  --region "$REGION" \
  --secret-id "${PREFIX}/consul/server" \
  --secret-string "file://$WORKDIR/server.json"

aws secretsmanager put-secret-value \
  --region "$REGION" \
  --secret-id "${PREFIX}/consul/client" \
  --secret-string "file://$WORKDIR/client.json"

echo "Consul server and client secrets have a new version in ${REGION}. The replica receives it. Roll the Auto Scaling groups so nodes pick it up."
echo "Registry credentials are separate. When you have them:"
echo "  aws secretsmanager put-secret-value --secret-id ${PREFIX}/registry --secret-string '{\"username\":\"...\",\"password\":\"...\",\"registry\":\"ghcr.io\"}'"
