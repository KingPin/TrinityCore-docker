#!/usr/bin/env bash
# Shared helpers, sourced by the other scripts in this image.
set -euo pipefail

log() {
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2
}

die() {
  log "$*"
  exit 1
}

# Connection options shared by every client call. The bundled DB is on the private
# Compose network, so TLS is off unless DB_TLS=1. Passwords go through MYSQL_PWD only.
_db_args() {
  local tls=--skip-ssl
  [[ ${DB_TLS:-0} != 1 ]] || tls=--ssl
  printf '%s\n' "--host=${DB_HOST:-db}" "--port=${DB_PORT:-3306}" "$tls"
}

db_query() {
  local args
  mapfile -t args < <(_db_args)
  MYSQL_PWD="${DB_PASSWORD:-}" mariadb -N -B "${args[@]}" --user=trinity -e "$1"
}

db_root_query() {
  local args
  mapfile -t args < <(_db_args)
  MYSQL_PWD="${DB_ROOT_PASSWORD:-}" mariadb -N -B "${args[@]}" --user=root -e "$1"
}

# A user without PROCESS still sees all threads of its own account.
require_servers_stopped() {
  local n
  n="$(db_query "SELECT COUNT(*) FROM information_schema.processlist WHERE user='trinity' AND id<>CONNECTION_ID()")" \
    || die "Cannot check whether the servers are running. Check that the database is running and that DB_PASSWORD is correct."
  [[ $n -eq 0 ]] || die "Stop the servers first: docker compose stop authserver worldserver."
}

# Ping exits 0 once the server answers, even if access is denied.
wait_for_db() {
  local args i
  mapfile -t args < <(_db_args)
  for ((i = 0; i < 60; i++)); do
    if mariadb-admin ping "${args[@]}" --silent >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  die "The database did not answer within 60 seconds. Check that the db service is running."
}
