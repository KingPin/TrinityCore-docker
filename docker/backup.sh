#!/usr/bin/env bash
# Usage: backup.sh [loop|now|prune|restore <folder>|run <reason>]
set -euo pipefail

# shellcheck source=docker/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BACKUP_ROOT=/backups
# Seconds between checks for a due daily backup; also the retry delay after a failure.
INTERVAL=3600
KEEP_DAYS="${BACKUP_KEEP_DAYS:-7}"
# 0 is refused: prune would delete the daily backup the loop just made.
[[ $KEEP_DAYS =~ ^[1-9][0-9]*$ ]] || die "BACKUP_KEEP_DAYS must be a whole number of days, 1 or more, such as 7."

run_backup() {
  local reason="$1" name tmp args
  name="$(date -u +%Y%m%dT%H%M%SZ)-$reason"
  tmp="$BACKUP_ROOT/.tmp-$name"
  mapfile -t args < <(_db_args)
  mkdir -p "$tmp" || die "Cannot write to /backups. Check the permissions of the backup directory."
  if ! MYSQL_PWD="${DB_PASSWORD:-}" mariadb-dump "${args[@]}" --user=trinity \
      --single-transaction --routines --triggers --add-drop-database \
      --databases auth characters world | gzip >"$tmp/trinity.sql.gz" \
    || ! gzip -t "$tmp/trinity.sql.gz" \
    || [[ "$(gunzip -c "$tmp/trinity.sql.gz" | tail -n 1)" != "-- Dump completed"* ]]; then
    rm -rf "$tmp"
    die "The backup failed. Check that the database is running and that DB_PASSWORD is correct."
  fi
  mv "$tmp" "$BACKUP_ROOT/$name" || die "Cannot finish the backup in /backups. Check free disk space and permissions."
  echo "$BACKUP_ROOT/$name"
}

prune() {
  find "$BACKUP_ROOT" -maxdepth 1 -type d -name '*-daily' -mmin "+$((KEEP_DAYS * 1440))" -exec rm -rf {} +
  find "$BACKUP_ROOT" -maxdepth 1 -type d -name '.tmp-*' -mtime +1 -exec rm -rf {} +
}

restore() {
  local folder="${1:-}"
  [[ -n $folder && -f "$BACKUP_ROOT/$folder/trinity.sql.gz" ]] \
    || die "Backup not found. Pass the name of a folder inside the backups directory."
  local args
  mapfile -t args < <(_db_args)
  require_servers_stopped
  gunzip -c "$BACKUP_ROOT/$folder/trinity.sql.gz" \
    | MYSQL_PWD="${DB_PASSWORD:-}" mariadb "${args[@]}" --user=trinity \
    || die "The restore failed. Check that the database is running and that DB_PASSWORD is correct."
  echo "Restored $folder. Set TC_IMAGE_TAG to the tag that made this backup, then run docker compose up -d."
}

loop() {
  if [[ "${BACKUP_ENABLED:-1}" == 0 ]]; then
    log "Backups are disabled (BACKUP_ENABLED=0)."
    exec sleep infinity
  fi
  while true; do
    if [[ -z "$(find "$BACKUP_ROOT" -maxdepth 1 -type d -name '*-daily' -mmin -1440 -print -quit)" ]]; then
      # A failed dump must not stop the loop; the next interval retries.
      ( run_backup daily >/dev/null && prune ) || log "Daily backup failed. Retrying in $INTERVAL seconds."
    fi
    sleep "$INTERVAL"
  done
}

case "${1:-loop}" in
  run)     [[ -n ${2:-} ]] || die "Usage: backup.sh run <reason>"; run_backup "$2" ;;
  now)     run_backup manual && prune ;;
  prune)   prune ;;
  restore) restore "${2:-}" ;;
  loop)    loop ;;
  *)       die "Usage: backup.sh [loop|now|prune|restore <folder>]" ;;
esac
