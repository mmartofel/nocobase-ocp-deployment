#!/bin/bash
# Imports the NocoBase Ticket System demo data into the running OpenShift deployment.
#
# Prerequisites:
#   - oc CLI installed and logged into the cluster
#   - Cluster context pointing at the project/namespace that holds this deployment
#   - ticketing/nocobase_backup.sql present (already included in this directory)
#
# The script will:
#   1. Scale down the NocoBase pod to avoid schema conflicts
#   2. Strip the one superuser-only statement from the dump
#   3. Clear the existing public schema in the nocobase database
#   4. Import the ticketing SQL
#   5. Scale NocoBase back up
#
# Re-running the script is safe; it will wipe and re-import each time.

set -euo pipefail

NAMESPACE="nocobase"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SQL_SOURCE="$SCRIPT_DIR/nocobase_backup.sql"
PREPARED_SQL="/tmp/nocobase_import_prepared.sql"

# ── Preflight ───────────────────────────────────────────────────────────────

if ! command -v oc &>/dev/null; then
  echo "ERROR: 'oc' CLI not found. Install it and log into the cluster first." >&2
  exit 1
fi

if [[ ! -f "$SQL_SOURCE" ]]; then
  echo "ERROR: SQL file not found: $SQL_SOURCE" >&2
  exit 1
fi

PG_POD=$(oc -n "$NAMESPACE" get pod -l app=postgres \
           -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
if [[ -z "$PG_POD" ]]; then
  echo "ERROR: No running postgres pod found in namespace '$NAMESPACE'." >&2
  exit 1
fi
echo "Postgres pod: $PG_POD"

DB_PASSWORD=$(oc -n "$NAMESPACE" get secret nocobase-secret \
               -o jsonpath='{.data.POSTGRESQL_PASSWORD}' | base64 --decode)

# ── Ensure NocoBase is scaled back up even on failure ───────────────────────

cleanup() {
  echo ""
  echo "Scaling NocoBase back to 1 replica..."
  oc -n "$NAMESPACE" scale deployment/nocobase --replicas=1 || true
}
trap cleanup EXIT

# ── Scale down NocoBase ──────────────────────────────────────────────────────

echo "Scaling down NocoBase deployment..."
oc -n "$NAMESPACE" scale deployment/nocobase --replicas=0

# ── Prepare SQL ─────────────────────────────────────────────────────────────

# The dump contains one superuser-only statement that the 'nocobase' role cannot
# run: "ALTER SCHEMA public OWNER TO nocobase"
# In the RHEL PG image the nocobase user is the DB owner, so it already controls
# the public schema — this statement is redundant and safe to drop.
echo "Preparing SQL (removing superuser-only statement)..."
grep -v "ALTER SCHEMA public OWNER TO nocobase;" "$SQL_SOURCE" > "$PREPARED_SQL"

# ── Copy SQL to the postgres pod ─────────────────────────────────────────────

echo "Copying SQL file to pod ($(du -sh "$PREPARED_SQL" | cut -f1))..."
oc cp "$PREPARED_SQL" "$NAMESPACE/$PG_POD:/tmp/nocobase_import.sql"

# ── Clear existing schema ────────────────────────────────────────────────────

# Drop and recreate the public schema so we start with a clean slate.
# The nocobase user is the database owner (pg_database_owner) so it can
# drop and recreate the public schema it effectively owns.
echo "Clearing existing public schema..."
oc exec -n "$NAMESPACE" "$PG_POD" -- bash -c \
  "PGPASSWORD='$DB_PASSWORD' psql -h 127.0.0.1 -U nocobase -d nocobase \
   -c 'DROP SCHEMA public CASCADE; CREATE SCHEMA public; GRANT ALL ON SCHEMA public TO nocobase;'"

# ── Import ───────────────────────────────────────────────────────────────────

echo "Importing ticketing system data (this may take a couple of minutes)..."
oc exec -n "$NAMESPACE" "$PG_POD" -- bash -c \
  "PGPASSWORD='$DB_PASSWORD' psql -h 127.0.0.1 -U nocobase -d nocobase \
   -f /tmp/nocobase_import.sql" 2>&1 | tail -5

# ── Done — cleanup trap scales NocoBase back up ──────────────────────────────

echo ""
echo "Import complete."

# Disable the trap — we handle scale-up explicitly here so we can follow status.
trap - EXIT
echo "Scaling NocoBase back to 1 replica..."
oc -n "$NAMESPACE" scale deployment/nocobase --replicas=1
oc -n "$NAMESPACE" rollout status deployment/nocobase

ROUTE=$(oc -n "$NAMESPACE" get route nocobase -o jsonpath='{.spec.host}' 2>/dev/null || echo "")
echo ""
echo "Ticketing demo is live at: https://$ROUTE"
