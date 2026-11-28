#!/usr/bin/env bash
set -euo pipefail

PUID="${PUID:-1000}"
PGID="${PGID:-1000}"

if [[ -r /opt/trinitycore/REVISION ]]; then
  read -r TC_IMAGE_REVISION TC_IMAGE_REVISION_DATE < /opt/trinitycore/REVISION
  export TC_IMAGE_REVISION TC_IMAGE_REVISION_DATE
fi

if [[ $(id -u) -eq 0 ]]; then
  for dir in /data /logs /backups; do
    if [[ -d $dir && $(stat -c %u:%g "$dir") != "$PUID:$PGID" ]]; then
      chown -R "$PUID:$PGID" "$dir"
    fi
  done
  exec setpriv --reuid="$PUID" --regid="$PGID" --clear-groups "$0" "$@"
fi

# shellcheck source=docker/lib.sh
source /usr/local/bin/lib.sh

mode="${1:-}"
[[ $# -gt 0 ]] && shift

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
