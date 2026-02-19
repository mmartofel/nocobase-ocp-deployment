# CLAUDE.md
This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

Kubernetes/OpenShift manifests for deploying NocoBase (a no-code database platform) with a Red Hat PostgreSQL backend on OpenShift. See README.md for deployment and usage details.

## Key conventions to preserve

- **ConfigMap vs Secret split**: `configmap.yaml` holds only non-sensitive values; secrets go in `secret.yaml` — never move passwords or credentials into ConfigMap.

- **Two password keys, same value**: `DB_PASSWORD` (consumed by the `nocobase/nocobase` image) and `POSTGRESQL_PASSWORD` (consumed by the Red Hat PG image) are separate keys in `secret.yaml` but MUST hold the same value — they map to different env var names required by two different container images.

- **Service name must match**: `DB_HOST: postgres` in `configmap.yaml` must exactly match the name of the `postgres` Service — changing either without changing the other will break connectivity.

- **SCC rolebinding is required**: `scc-rolebinding.yaml` grants the `nocobase` ServiceAccount the `anyuid` SCC because the upstream `nocobase/nocobase` image runs as root. Removing this will cause NocoBase pods to fail OpenShift admission control.

- **Use the Red Hat PostgreSQL image**: PostgreSQL runs on `registry.redhat.io/rhel9/postgresql-16`, not the upstream `postgres:*` Docker Hub image. The env var names differ — this image uses `POSTGRESQL_*` (e.g. `POSTGRESQL_PASSWORD`, `POSTGRESQL_DATABASE`) not `POSTGRES_*`.

## Apply / verify commands

Run these after making changes:

```bash
oc apply -k .
oc -n nocobase rollout status deployment/nocobase
curl https://$(oc -n nocobase get route nocobase -o jsonpath='{.spec.host}')/api/__health_check
```

## Adding new configuration

- Non-sensitive values (URLs, feature flags, ports): add to `configmap.yaml` and reference via `envFrom` or `env` in `nocobase-deployment.yaml`.
- Sensitive values (passwords, tokens, keys): add to `secret.yaml` and reference via `secretKeyRef` in `nocobase-deployment.yaml`.
- Both the manifest source (`configmap.yaml` or `secret.yaml`) and the deployment (`nocobase-deployment.yaml`) must be updated together when adding new env vars.

## Upgrading NocoBase

Pin to a specific version tag in `nocobase-deployment.yaml` (e.g. `nocobase/nocobase:1.7.14`) — never use `latest`. After updating the tag:

```bash
oc rollout restart deployment/nocobase
```

## Storage sizes

| PVC | File | Current size |
|---|---|---|
| PostgreSQL data | `postgres-pvc.yaml` | 3Gi |
| NocoBase uploads | `nocobase-pvc.yaml` | 10Gi |

PVCs cannot be shrunk after creation. To resize: delete the deployment, delete the PVC, update the size in the manifest, then re-apply.
