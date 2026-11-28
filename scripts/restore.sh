#!/usr/bin/env bash
# Restores a backup into an EMPTY database. Practise this on staging every quarter.
# Usage: TARGET_DATABASE_URL=postgresql://... ./scripts/restore.sh backups/sarthi-XXXX.dump
set -euo pipefail
: "${TARGET_DATABASE_URL:?Set TARGET_DATABASE_URL (an empty database)}"
FILE="${1:?Give the dump file}"
pg_restore --no-owner --exit-on-error --dbname="$TARGET_DATABASE_URL" "$FILE"
echo "Restored $FILE"
