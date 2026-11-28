#!/usr/bin/env bash
# Usage: tests/stack-test.sh [test_name ...]   (default: every test_* function, in file order)
# shellcheck disable=SC2329,SC2016  # test_* and helpers are called indirectly; backticks are literal SQL quoting
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
export TC_IMAGE="${TC_IMAGE:-trinitycore}"
export TC_IMAGE_TAG="${TC_IMAGE_TAG:-test}"
BACKUP_DIR="$(mktemp -d)"
export BACKUP_DIR
FAILED=0

compose() { docker compose -p tc-test --env-file tests/test.env "$@"; }
sql_as_root() { compose exec -T -e MYSQL_PWD="$(grep '^DB_ROOT_PASSWORD=' tests/test.env | cut -d= -f2-)" db mariadb -uroot -N -B -e "$1"; }
sql_as_trinity() { compose exec -T -e MYSQL_PWD="$(grep '^DB_PASSWORD=' tests/test.env | cut -d= -f2-)" db mariadb -utrinity -N -B -e "$1"; }
# Start the db and create the three DBs, the trinity user and auth.account.
backup_setup() {
  docker run --rm -v "$BACKUP_DIR:/x" alpine find /x -mindepth 1 -delete
  compose up -d --wait db >/dev/null
  sql_as_root "CREATE DATABASE auth; CREATE DATABASE characters; CREATE DATABASE world;
    CREATE USER 'trinity'@'%' IDENTIFIED BY '$(grep '^DB_PASSWORD=' tests/test.env | cut -d= -f2-)';
    GRANT ALL ON auth.* TO 'trinity'@'%'; GRANT ALL ON characters.* TO 'trinity'@'%'; GRANT ALL ON world.* TO 'trinity'@'%';
    CREATE TABLE auth.account (id INT);"
}
backup() { compose run --rm --no-deps -T backup "$@"; }
assert_eq() { [[ "$1" == "$2" ]] || { echo "expected '$2', got '$1'" >&2; return 1; }; }
assert_contains() { [[ "$1" == *"$2"* ]] || { echo "expected to find '$2' in: $1" >&2; return 1; }; }
reset() { compose down -v --remove-orphans >/dev/null 2>&1 || true; }
cleanup() { reset; rm -rf "$BACKUP_DIR"; }
trap cleanup EXIT

# Rendered config as JSON with every profile on (inactive profiles are omitted otherwise).
config_json() { COMPOSE_PROFILES=db,tools compose config --format json; }

test_compose_config() {
  env -u TC_IMAGE -u TC_IMAGE_TAG docker compose --env-file .env.example config -q
  compose config -q
  local out
  out="$(env -u TC_IMAGE_TAG docker compose --env-file tests/test.env config -q 2>&1)" && { echo "config passed without TC_IMAGE_TAG" >&2; return 1; }
  assert_contains "$out" TC_IMAGE_TAG
  local json
  json="$(config_json)"
  assert_eq "$(jq -r '[.services | to_entries[] | select(.value.environment.DB_ROOT_PASSWORD != null) | .key] | join(",")' <<<"$json")" init
  assert_eq "$(jq -r '[.services | to_entries[] | select(.value.environment.ADMIN_PASSWORD != null) | .key] | join(",")' <<<"$json")" init
  assert_eq "$(jq -r '.services.extract.environment.DB_PASSWORD // "none"' <<<"$json")" none
  assert_eq "$(jq -r '.services.authserver.environment.TC_UPDATES_ENABLE_DATABASES' <<<"$json")" 0
  assert_eq "$(jq -r '.services.worldserver.environment.TC_UPDATES_ENABLE_DATABASES' <<<"$json")" 0
}

test_db_not_published() {
  local json
  json="$(config_json)"
  assert_eq "$(jq -r '.services.db.ports // [] | length' <<<"$json")" 0
  assert_eq "$(jq -r '[.services[].ports // [] | .[].published] | sort | join(",")' <<<"$json")" 3724,8085
}

test_backup_now() {
  backup_setup
  backup now >/dev/null
  local dirs
  dirs=("$BACKUP_DIR"/*-manual)
  assert_eq "${#dirs[@]}" 1
  [[ -s "${dirs[0]}/trinity.sql.gz" ]]
  local dump
  dump="$(gunzip -c "${dirs[0]}/trinity.sql.gz")"
  assert_contains "$dump" 'CREATE DATABASE'
  assert_contains "$dump" '`auth`'
  assert_contains "$dump" '`characters`'
  assert_contains "$dump" '`world`'
  assert_contains "$dump" 'CREATE TABLE `account`'
  assert_eq "$(find "$BACKUP_DIR" -maxdepth 1 -name '.tmp-*' | wc -l)" 0
}

test_backup_prune() {
  backup_setup
  local n
  for n in 20200101T000000Z-daily 20200101T000000Z-manual .tmp-20200101T000000Z-daily; do
    mkdir "$BACKUP_DIR/$n"
    touch -d '30 days ago' "$BACKUP_DIR/$n"
  done
  backup now >/dev/null
  [[ ! -e "$BACKUP_DIR/20200101T000000Z-daily" ]]
  [[ ! -e "$BACKUP_DIR/.tmp-20200101T000000Z-daily" ]]
  [[ -d "$BACKUP_DIR/20200101T000000Z-manual" ]]
}

test_backup_disabled() {
  backup_setup
  trap 'docker rm -f tc-test-backup-off >/dev/null 2>&1' RETURN
  BACKUP_ENABLED=0 compose run -d --no-deps --name tc-test-backup-off backup >/dev/null
  sleep 5
  assert_eq "$(docker inspect -f '{{.State.Running}}' tc-test-backup-off)" true
  assert_eq "$(find "$BACKUP_DIR" -mindepth 1 | wc -l)" 0
}

test_backup_loop_survives_failure() {
  backup_setup
  trap 'docker rm -f tc-test-backup-fail >/dev/null 2>&1' RETURN
  DB_PASSWORD=wrong BACKUP_INTERVAL=3 compose run -d --no-deps --name tc-test-backup-fail backup >/dev/null
  sleep 8
  assert_eq "$(docker inspect -f '{{.State.Running}}' tc-test-backup-fail)" true
  assert_contains "$(docker logs tc-test-backup-fail 2>&1)" "Daily backup failed"
  assert_eq "$(find "$BACKUP_DIR" -mindepth 1 | wc -l)" 0
}

test_backup_root_owned_dir() {
  backup_setup
  docker run --rm -v "$BACKUP_DIR:/x" alpine mkdir /x/sub
  BACKUP_DIR="$BACKUP_DIR/sub" backup now >/dev/null
  [[ -n "$(ls "$BACKUP_DIR"/sub/*-manual/trinity.sql.gz)" ]]
}

test_backup_restore() {
  backup_setup
  sql_as_trinity "INSERT INTO auth.account VALUES (1)"
  local folder
  folder="$(basename "$(backup now | tail -n 1)")"
  sql_as_trinity "CREATE TABLE auth.newer (id INT); INSERT INTO auth.account VALUES (2)"
  assert_contains "$(backup restore "$folder")" "Restored $folder."
  assert_eq "$(sql_as_trinity "SELECT GROUP_CONCAT(id) FROM auth.account")" 1
  assert_eq "$(sql_as_trinity "SHOW TABLES FROM auth LIKE 'newer'")" ""
}

test_backup_failure_leaves_nothing() {
  backup_setup
  local rc=0
  DB_PASSWORD=wrong backup now >/dev/null 2>&1 || rc=$?
  [[ $rc -ne 0 ]]
  assert_eq "$(find "$BACKUP_DIR" -mindepth 1 | wc -l)" 0
}

main() {
  local tests=("$@") t out rc
  if ((${#tests[@]} == 0)); then
    mapfile -t tests < <(grep -oE '^test_[A-Za-z0-9_]+' "${BASH_SOURCE[0]}")
  fi
  for t in "${tests[@]}"; do
    reset
    # No if/||/&& around the call: set -e must stay active inside the test.
    set +e
    out="$(set -e; "$t" 2>&1)"
    rc=$?
    set -e
    if ((rc == 0)); then
      echo "PASS $t"
    else
      echo "FAIL $t: $out"
      FAILED=1
    fi
  done
  exit "$FAILED"
}

main "$@"
