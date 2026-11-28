#!/usr/bin/env bash
# Daily database backup. Writes a compressed dump and removes dumps older than KEEP_DAYS.
# Usage: DATABASE_URL=postgresql://... BACKUP_DIR=/var/backups/sarthi ./scripts/backup.sh
# Copy the folder to DigitalOcean Spaces (Bangalore) afterwards, e.g. with `s3cmd sync` or `rclone`.
# Data must stay in India: never copy backups to a service outside the agreed list.
set -euo pipefail
: "${DATABASE_URL:?Set DATABASE_URL}"
BACKUP_DIR="${BACKUP_DIR:-./backups}"
KEEP_DAYS="${KEEP_DAYS:-14}"
mkdir -p "$BACKUP_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
FILE="$BACKUP_DIR/sarthi-$STAMP.dump"
pg_dump --format=custom --no-owner --dbname="$DATABASE_URL" --file="$FILE"
# A dump that cannot be listed is not a backup.
pg_restore --list "$FILE" > /dev/null
find "$BACKUP_DIR" -name 'sarthi-*.dump' -mtime +"$KEEP_DAYS" -delete
echo "Backup written: $FILE ($(du -h "$FILE" | cut -f1))"
