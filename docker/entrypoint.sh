#!/usr/bin/env bash
set -euo pipefail

PUID="${PUID:-1000}"
PGID="${PGID:-1000}"

if ! [[ $PUID =~ ^[1-9][0-9]*$ && $PGID =~ ^[1-9][0-9]*$ ]]; then
  echo "PUID and PGID must be positive whole numbers; TrinityCore does not run as root." >&2
  exit 1
fi

if [[ -r /opt/trinitycore/REVISION ]]; then
  read -r TC_IMAGE_REVISION TC_IMAGE_REVISION_DATE < /opt/trinitycore/REVISION
  export TC_IMAGE_REVISION TC_IMAGE_REVISION_DATE
fi

if [[ $(id -u) -eq 0 ]]; then
  for dir in /data /logs /backups; do
    # Any entry with another owner, not just the top directory (e.g. files restored as root).
    if [[ -d $dir && -n $(find "$dir" \( ! -user "$PUID" -o ! -group "$PGID" \) -print -quit 2>/dev/null) ]]; then
      chown -R "$PUID:$PGID" "$dir" 2>/dev/null \
        || echo "Note: cannot change the owner of $dir (read-only mount?). Continuing." >&2
    fi
  done
  exec setpriv --reuid="$PUID" --regid="$PGID" --clear-groups "$0" "$@"
fi

# shellcheck source=docker/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[[ ${DB_TLS:-0} =~ ^[01]$ ]] || die "DB_TLS must be 0 or 1."
if [[ ${DB_TLS:-0} == 1 ]]; then
  # TrinityCore reads an optional sixth field; "ssl" makes the servers and the updater require TLS.
  for v in TC_LOGIN_DATABASE_INFO TC_WORLD_DATABASE_INFO TC_CHARACTER_DATABASE_INFO; do
    [[ -z ${!v:-} ]] || export "$v=${!v};ssl"
  done
fi

[[ $# -gt 0 ]] || die "Usage: entrypoint.sh <init|backup|extract|authserver|worldserver|command> [args]"
mode="$1"
shift

case "$mode" in
  init)    exec /usr/local/bin/init.sh "$@" ;;
  backup)  exec /usr/local/bin/backup.sh "${@:-loop}" ;;
  extract) exec /usr/local/bin/extract.sh "$@" ;;
  authserver) exec authserver "$@" ;;
  worldserver)
    [[ -d /data/dbc && -d /data/maps ]] || die "No client data. Run: docker compose run --rm extract"
    [[ -d /data/vmaps ]] || log "Warning: /data/vmaps is missing. Line of sight will not work."
    [[ -d /data/mmaps ]] || log "Warning: /data/mmaps is missing. Creatures will not pathfind."
    exec worldserver "$@"
    ;;
  *) exec "$mode" "$@" ;;
esac
