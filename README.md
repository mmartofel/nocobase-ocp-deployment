# NocoBase on Red Hat OpenShift

Kustomize manifests to deploy [NocoBase](https://www.nocobase.com/) on OpenShift with:

- **NocoBase** — `nocobase/nocobase:latest`
- **PostgreSQL 16** — `registry.redhat.io/rhel9/postgresql-16` (Red Hat certified image)

## Prerequisites

- OpenShift 4.x cluster with `oc` CLI authenticated
- Cluster-admin role (needed to apply the `anyuid` SCC binding)
- Pull access to `registry.redhat.io` (clusters with a valid Red Hat subscription already have this configured)

## Quick Start

### 1. Set secrets

Edit `secret.yaml` and replace the placeholder values:

```yaml
stringData:
  APP_KEY: "REPLACE_WITH_RANDOM_32_CHAR_SECRET_KEY"   # generate with: openssl rand -hex 32
  DB_PASSWORD: "REPLACE_WITH_STRONG_DB_PASSWORD"
  POSTGRESQL_PASSWORD: "REPLACE_WITH_STRONG_DB_PASSWORD"   # must match DB_PASSWORD
```

> **Warning:** Do not commit `secret.yaml` with real values to version control.
> Consider using [Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets) or
> an External Secrets Operator for GitOps workflows.

### 2. (Optional) Set a custom hostname

Edit `nocobase-route.yaml` and uncomment the `host` field:

```yaml
spec:
  host: nocobase.apps.example.com
```

If left empty, OpenShift auto-generates: `nocobase-nocobase.<cluster-apps-domain>`

### 3. Deploy

```bash
oc apply -k .
```

### 4. Monitor rollout

```bash
oc -n nocobase get pods -w
oc -n nocobase rollout status deployment/postgres
oc -n nocobase rollout status deployment/nocobase
```

### 5. Get the URL

```bash
oc -n nocobase get route nocobase -o jsonpath='{.spec.host}'
```

Open `https://<host>` in your browser — the NocoBase setup wizard will appear on first run.

## Architecture

```
                    ┌──────────────┐
Internet ──HTTPS──► │  OCP Route   │ (edge TLS)
                    └──────┬───────┘
                           │ :13000
                    ┌──────▼───────┐     ┌──────────────────┐
                    │   NocoBase   │────►│   PostgreSQL 16   │
                    │  (Deployment)│     │   (Deployment)    │
                    └──────────────┘     └──────────────────┘
                    PVC: 10Gi RWO        PVC: 3Gi RWO
```

**Security:**
- NocoBase runs under the `nocobase` ServiceAccount with the `anyuid` SCC
  (the upstream image runs as root)
- PostgreSQL runs under the `default` ServiceAccount with the `restricted` SCC
  (the Red Hat image runs as UID 26)
- Passwords are stored in a Kubernetes Secret, never in the ConfigMap

## Configuration

| File | Purpose |
|---|---|
| `configmap.yaml` | Non-sensitive environment variables (DB host, port, name, user) |
| `secret.yaml` | Sensitive values: `APP_KEY`, `DB_PASSWORD`, `POSTGRESQL_PASSWORD` |
| `nocobase-route.yaml` | External hostname and TLS settings |
| `nocobase-pvc.yaml` | Storage for uploaded files and plugins (default: 10Gi) |
| `postgres-pvc.yaml` | Database storage (default: 3Gi) |

## Ticketing Demo

NocoBase ships with no example data. This repo includes an import script that loads the official NocoBase ticket-system demo dataset into the running PostgreSQL instance.

### Download the SQL archive

Download the source archive from the NocoBase docs site and extract it into `ticketing/`:

```bash
curl -L https://static-docs.nocobase.com/nocobase_tts_alpha_sql_inserts_260107_01.zip \
  -o ticketing/nocobase_tts_alpha_sql_inserts_260107_01.zip
unzip ticketing/nocobase_tts_alpha_sql_inserts_260107_01.zip -d ticketing/
```

The extracted file (`nocobase_backup.sql`) is excluded from git via `.gitignore`.

### Run the import

```bash
./ticketing/import.sh
```

The script:
1. Scales down the `nocobase` deployment to avoid active DB connections
2. Wipes and recreates the database
3. Copies `ticketing/nocobase_backup.sql` into the postgres pod and imports it via `psql`
4. Scales `nocobase` back up

The script is safe to re-run — each run wipes and reimports from scratch.

## Teardown

```bash
oc delete -k .
```

> PersistentVolumeClaims are NOT deleted automatically. To also remove data:
> ```bash
> oc -n nocobase delete pvc --all
> ```
