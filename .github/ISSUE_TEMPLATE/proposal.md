---
name: Change proposal
about: A change to the reference that preserves the constraints in AGENTS.md
title: ""
labels: proposal
---

## What should change

## What constraint it keeps

Raft size, instance-role separation, no secrets in state, region pair, and ingress policy are the usual ones. Say which still hold.

## What it must not do

For example: scale servers, open `0.0.0.0/0`, enable ACLs at boot, put a CMK on the ELB log bucket.
