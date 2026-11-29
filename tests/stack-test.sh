#!/usr/bin/env bash
# Usage: tests/stack-test.sh [test_name ...]   (default: every test_* function, in file order)
# shellcheck disable=SC2329,SC2016  # test_* and helpers are called indirectly; backticks are literal SQL quoting
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
export TC_IMAGE="${TC_IMAGE:-trinitycore}"
export TC_IMAGE_TAG="${TC_IMAGE_TAG:-test}"
# Containers must run as the host user so the host can read what they write. PUID cannot be 0.
PUID="$(id -u)" PGID="$(id -g)"
((PUID != 0)) || { PUID=1000 PGID=1000; }
export PUID PGID
BACKUP_DIR="$(mktemp -d)"
chmod 755 "$BACKUP_DIR"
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
  env -u TC_IMAGE -u TC_IMAGE_TAG DB_PASSWORD=x docker compose --env-file .env.example config -q
  compose config -q
  local out
  # .env.example ships empty passwords, so Compose must stop until the user sets DB_PASSWORD.
  out="$(env -u TC_IMAGE -u TC_IMAGE_TAG -u DB_PASSWORD docker compose --env-file .env.example config -q 2>&1)" && { echo "example config passed without DB_PASSWORD" >&2; return 1; }
  assert_contains "$out" DB_PASSWORD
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

test_db_tls() {
  compose up -d --wait db >/dev/null
  # This user can only log in over TLS, so each step below proves its client used TLS:
  # the mariadb client, the worldserver updater (fresh install) and authserver.
  sql_as_root "CREATE USER 'trinity'@'%' IDENTIFIED BY '$(grep '^DB_PASSWORD=' tests/test.env | cut -d= -f2-)' REQUIRE SSL"
  DB_TLS=1 init_run >/dev/null 2>&1
  DB_TLS=1 compose up -d authserver >/dev/null 2>&1
  local i
  for ((i = 0; i < 60; i++)); do bash -c '</dev/tcp/127.0.0.1/3724' 2>/dev/null && break; sleep 1; done
  ((i < 60)) || { echo "authserver did not start over TLS" >&2; return 1; }
  local out rc=0
  out="$(DB_TLS=0 init_run 2>&1)" || rc=$?
  ((rc != 0)) || { echo "DB_TLS=0 should fail for a REQUIRE SSL user" >&2; return 1; }
  rc=0
  out="$(DB_TLS=yes init_run 2>&1)" || rc=$?
  ((rc != 0)) || { echo "DB_TLS=yes should be refused" >&2; return 1; }
  assert_contains "$out" DB_TLS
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
  # BACKUP_KEEP_DAYS=7 means 168 hours, not 8 full days.
  mkdir "$BACKUP_DIR/20200102T000000Z-daily" "$BACKUP_DIR/20200103T000000Z-daily"
  touch -d '169 hours ago' "$BACKUP_DIR/20200102T000000Z-daily"
  touch -d '167 hours ago' "$BACKUP_DIR/20200103T000000Z-daily"
  backup now >/dev/null
  [[ ! -e "$BACKUP_DIR/20200102T000000Z-daily" ]]
  [[ -d "$BACKUP_DIR/20200103T000000Z-daily" ]]
  [[ ! -e "$BACKUP_DIR/20200101T000000Z-daily" ]]
  [[ ! -e "$BACKUP_DIR/.tmp-20200101T000000Z-daily" ]]
  [[ -d "$BACKUP_DIR/20200101T000000Z-manual" ]]
}

test_backup_keep_days_zero_refused() {
  backup_setup
  local out rc=0
  out="$(BACKUP_KEEP_DAYS=0 backup now 2>&1)" || rc=$?
  ((rc != 0)) || { echo "BACKUP_KEEP_DAYS=0 should be refused" >&2; return 1; }
  assert_contains "$out" BACKUP_KEEP_DAYS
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
  DB_PASSWORD=wrong compose run -d --no-deps --name tc-test-backup-fail backup >/dev/null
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

test_restore_wrong_db_password() {
  backup_setup
  mkdir "$BACKUP_DIR/x"
  echo | gzip >"$BACKUP_DIR/x/trinity.sql.gz"
  local out rc=0
  out="$(DB_PASSWORD=wrong backup restore x 2>&1)" || rc=$?
  ((rc != 0)) || { echo "restore should fail" >&2; return 1; }
  assert_contains "$out" "Cannot check whether the servers are running"
}

test_backup_failure_leaves_nothing() {
  backup_setup
  local rc=0
  DB_PASSWORD=wrong backup now >/dev/null 2>&1 || rc=$?
  [[ $rc -ne 0 ]]
  assert_eq "$(find "$BACKUP_DIR" -mindepth 1 | wc -l)" 0
}

# --- init service ---
init_run() { compose run --rm --no-deps -T init; }
# Run init, keep its output in $INIT_OUT and its exit code in $INIT_RC.
init_try() { INIT_RC=0; INIT_OUT="$(init_run 2>&1)" || INIT_RC=$?; }
init_fresh() { compose up -d --wait db >/dev/null; docker run --rm -v "$BACKUP_DIR:/x" alpine find /x -mindepth 1 -delete; init_run >/dev/null 2>&1; }
image_rev() { docker run --rm --entrypoint cat "$TC_IMAGE:$TC_IMAGE_TAG" /opt/trinitycore/REVISION; }
image_sha() { image_rev | cut -d' ' -f1; }
row() { sql_as_root "SELECT CONCAT_WS(' ', revision, revision_date, state) FROM auth.docker_revision WHERE id=1"; }
set_row() { # <sha> <date> <state>
  sql_as_root "REPLACE INTO auth.docker_revision VALUES (1, '$1', $2, '$3')"
}
backups() { find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -name "$1" | wc -l; }

test_init_fresh() {
  compose up -d --wait db >/dev/null
  docker run --rm -v "$BACKUP_DIR:/x" alpine find /x -mindepth 1 -delete
  init_run >/dev/null
  assert_eq "$(sql_as_root "SELECT CONCAT(a.username, ' ', x.SecurityLevel, ' ', x.RealmID) FROM auth.account a JOIN auth.account_access x ON x.AccountID=a.id")" "TESTGM 3 -1"
  assert_eq "$(sql_as_root "SELECT CONCAT_WS(' ', name, address, localAddress, port) FROM auth.realmlist WHERE id=1")" "TestRealm 10.0.0.5 10.0.0.5 8085"
  [[ "$(sql_as_root "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='world'")" -gt 100 ]]
  assert_eq "$(row)" "$(image_rev | sed 's/ \(.*\)/ \1 ok/')"
  assert_eq "$(backups '*')" 0
}

test_init_verifier_matches() {
  init_fresh
  local salt
  salt="$(sql_as_root "SELECT HEX(salt) FROM auth.account WHERE username='TESTGM'")"
  assert_eq "$(sql_as_root "SELECT CONCAT(HEX(salt), ' ', HEX(verifier)) FROM auth.account WHERE username='TESTGM'")" \
    "$(python3 tests/srp6_ref.py testgm testpass "$salt")"
}

test_init_idempotent() {
  init_fresh
  local salt
  salt="$(sql_as_root "SELECT HEX(salt) FROM auth.account WHERE username='TESTGM'")"
  # ClearOnlineAccounts only touches accounts that have a realmcharacters row.
  sql_as_root "REPLACE INTO auth.realmcharacters (realmid, acctid, numchars) SELECT 1, id, 1 FROM auth.account WHERE username='TESTGM';
    UPDATE auth.account SET online=1 WHERE username='TESTGM'"
  init_run >/dev/null
  assert_eq "$(sql_as_root "SELECT online FROM auth.account WHERE username='TESTGM'")" 1
  assert_eq "$(backups '*')" 0
  assert_eq "$(sql_as_root "SELECT HEX(salt) FROM auth.account WHERE username='TESTGM'")" "$salt"
}

test_init_upgrade_backup() {
  init_fresh
  sql_as_root "REPLACE INTO auth.realmcharacters (realmid, acctid, numchars) SELECT 1, id, 1 FROM auth.account WHERE username='TESTGM';
    UPDATE auth.account SET online=1 WHERE username='TESTGM'"
  set_row 1111111111111111111111111111111111111111 1 ok
  init_run >/dev/null
  local sha
  sha="$(image_sha)"
  assert_eq "$(backups "*-pre-upgrade-1111111-to-${sha:0:7}")" 1
  assert_eq "$(row)" "$(image_rev | sed 's/ \(.*\)/ \1 ok/')"
  # The updater ran, so the online flag was cleared.
  assert_eq "$(sql_as_root "SELECT online FROM auth.account WHERE username='TESTGM'")" 0
}

test_init_refuses_downgrade() {
  init_fresh
  set_row 2222222222222222222222222222222222222222 9999999999 ok
  mkdir "$BACKUP_DIR/20200101T000000Z-pre-upgrade-1111111-to-2222222"
  init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" docs/upgrade.md
  assert_contains "$INIT_OUT" "restore the backup 20200101T000000Z-pre-upgrade-1111111-to-2222222."
  [[ $INIT_OUT != */backups/2020* ]] || { echo "message names a path, not a folder" >&2; return 1; }
  assert_eq "$(row)" "2222222222222222222222222222222222222222 9999999999 ok"
}

test_init_allow_downgrade() {
  init_fresh
  set_row 2222222222222222222222222222222222222222 9999999999 ok
  ALLOW_DOWNGRADE=1 init_run >/dev/null
  assert_eq "$(backups '*-pre-upgrade-2222222-to-*')" 1
  assert_eq "$(row)" "$(image_rev | sed 's/ \(.*\)/ \1 ok/')"
}

test_init_resumes_pending() {
  init_fresh
  set_row "$(image_sha)" "$(image_rev | cut -d' ' -f2)" updating
  init_run >/dev/null
  assert_eq "$(backups '*')" 0
  assert_eq "$(row)" "$(image_rev | sed 's/ \(.*\)/ \1 ok/')"
}

test_init_refuses_foreign_pending() {
  init_fresh
  set_row 3333333333333333333333333333333333333333 1 updating
  init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" "did not finish"
}

test_init_lost_marker() {
  init_fresh
  sql_as_root "DROP TABLE auth.docker_revision"
  init_run >/dev/null
  assert_eq "$(backups "*-pre-upgrade-unknown-to-$(image_sha | cut -c1-7)")" 1
  assert_eq "$(row)" "$(image_rev | sed 's/ \(.*\)/ \1 ok/')"
}

test_restore_brings_back_revision() {
  init_fresh
  set_row 1111111111111111111111111111111111111111 1 ok
  local folder
  folder="$(basename "$(backup now | tail -n 1)")"
  init_run >/dev/null
  assert_eq "$(row)" "$(image_rev | sed 's/ \(.*\)/ \1 ok/')"
  backup restore "$folder" >/dev/null
  assert_eq "$(row)" "1111111111111111111111111111111111111111 1 ok"
}

test_init_change_me_refused() {
  compose up -d --wait db >/dev/null
  DB_PASSWORD=change-me init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" DB_PASSWORD
}

test_init_bad_db_password_chars() {
  compose up -d --wait db >/dev/null
  DB_PASSWORD='a;b' init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" DB_PASSWORD
}

test_init_requires_external_address() {
  compose up -d --wait db >/dev/null
  EXTERNAL_ADDRESS='' init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" EXTERNAL_ADDRESS
}

test_init_rejects_bad_admin_user() {
  init_fresh
  ADMIN_USER="x';DROP TABLE account;--" init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" "ADMIN_USER must be"
  assert_eq "$(sql_as_root "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='auth' AND table_name='account'")" 1
}

test_init_admin_password_removed() {
  init_fresh
  local before
  before="$(sql_as_root "SELECT CONCAT(HEX(salt), HEX(verifier)) FROM auth.account WHERE username='TESTGM'")"
  ADMIN_PASSWORD='' init_run >/dev/null
  assert_eq "$(sql_as_root "SELECT CONCAT(HEX(salt), HEX(verifier)) FROM auth.account WHERE username='TESTGM'")" "$before"
}

test_init_admin_password_required() {
  compose up -d --wait db >/dev/null
  ADMIN_PASSWORD='' init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" ADMIN_PASSWORD
}

test_init_wrong_db_password_message() {
  init_fresh
  DB_PASSWORD=otherpass1 init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" "first start"
}

# Start authserver and wait until it holds a database connection.
authserver_up() {
  compose up -d --no-deps authserver >/dev/null
  local i
  for ((i = 0; i < 60; i++)); do
    [[ "$(sql_as_root "SELECT COUNT(*) FROM information_schema.processlist WHERE user='trinity'")" -gt 0 ]] && return 0
    sleep 1
  done
  echo "authserver did not connect to the database within 60 s" >&2
  return 1
}

test_restore_refused_with_servers_up() {
  init_fresh
  local folder
  folder="$(basename "$(backup now | tail -n 1)")"
  authserver_up
  local rc=0 out
  out="$(backup restore "$folder" 2>&1)" || rc=$?
  [[ $rc -ne 0 ]]
  assert_contains "$out" "Stop the servers first"
  # init refuses to run the updater under a live server, and makes no backup.
  set_row 1111111111111111111111111111111111111111 1 ok
  init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" "Stop the servers first"
  assert_eq "$(backups '*-pre-upgrade-*')" 0
}

test_init_interrupted_first_install() {
  compose up -d --wait db >/dev/null
  sql_as_root "CREATE DATABASE world; CREATE TABLE world.half (id INT)"
  compose run --rm --no-deps -T --entrypoint sh init -c 'touch /logs/.init-fresh-in-progress'
  init_try
  [[ $INIT_RC -ne 0 ]]
  assert_contains "$INIT_OUT" docs/troubleshooting.md
  assert_contains "$INIT_OUT" "interrupted"
}

test_init_admin_hash_failure() {
  init_fresh
  local stub rc=0 out
  stub="$(mktemp)"
  printf '#!/bin/sh\nexit 1\n' >"$stub"
  chmod 755 "$stub"
  out="$(ADMIN_USER=other compose run --rm --no-deps -T -v "$stub:/opt/trinitycore/bin/tc-account:ro" init 2>&1)" || rc=$?
  rm -f "$stub"
  [[ $rc -ne 0 ]]
  assert_contains "$out" "password hash"
}

test_init_creates_realmcharacters() {
  init_fresh
  assert_eq "$(sql_as_root "SELECT COUNT(*) FROM auth.realmcharacters r JOIN auth.account a ON a.id=r.acctid WHERE a.username='TESTGM'")" 1
}

test_authserver_listens() {
  init_fresh
  compose up -d authserver >/dev/null
  local i
  for ((i = 0; i < 60; i++)); do
    if bash -c '</dev/tcp/127.0.0.1/3724' 2>/dev/null; then return 0; fi
    sleep 1
  done
  echo "authserver did not open port 3724 within 60 s" >&2
  return 1
}

# Run extract with the stub tools. WOW is a temp dir with Data/; extra args are compose run options.
WOW=""
extract() {
  [[ -n "$WOW" ]] || { WOW="$(mktemp -d)"; chmod 755 "$WOW"; mkdir "$WOW/Data"; }
  WOW_CLIENT_DIR="$WOW" compose run --rm -T -e TC_BIN_DIR=/stubs -v "$PWD/tests/fake-tools:/stubs:ro" "$@" extract
}
# Run a shell command against the extract data volume as root.
data_sh() { compose run --rm --no-deps -T --entrypoint sh extract -c "$1"; }

test_extract_runs_all_steps() {
  extract >/dev/null 2>&1
  assert_eq "$(data_sh 'cat /data/calls.log')" "mapextractor -i /wow -o /data
vmap4extractor -d /wow
vmap4assembler Buildings vmaps
mmaps_generator --threads $(data_sh nproc)"
  data_sh 'cd /data && test -e .done-maps && test -e .done-vmaps-extract && test -e .done-vmaps-assemble && test -e .done-mmaps && ! test -e Buildings'
}

test_extract_resumes() {
  local rc=0
  extract -e FAIL_STEP=vmap4assembler >/dev/null 2>&1 || rc=$?
  ((rc != 0)) || { echo "first run should fail" >&2; return 1; }
  data_sh 'rm /data/calls.log'
  extract >/dev/null 2>&1
  assert_eq "$(data_sh 'cut -d" " -f1 /data/calls.log' | tr '\n' ' ')" "vmap4assembler mmaps_generator "
}

test_extract_clears_buildings() {
  data_sh 'mkdir -p /data/Buildings && touch /data/Buildings/stale /data/.done-maps'
  extract >/dev/null 2>&1
}

test_extract_empty_output() {
  local out rc=0
  out="$(extract -e EMPTY_STEP=mapextractor 2>&1)" || rc=$?
  ((rc != 0)) || { echo "run should fail" >&2; return 1; }
  assert_contains "$out" "maps produced no output"
  data_sh '! test -e /data/.done-maps'
}

test_extract_done_mmaps_no_warning() {
  extract >/dev/null 2>&1
  local out
  out="$(extract 2>&1)"
  [[ $out != *"mmaps step can take hours"* ]] || { echo "warning shown with mmaps done" >&2; return 1; }
}

test_extract_skip_mmaps() {
  extract -e SKIP_MMAPS=1 >/dev/null 2>&1
  assert_eq "$(data_sh 'grep -c mmaps_generator /data/calls.log || true')" 0
}

test_extract_force() {
  extract >/dev/null 2>&1
  data_sh 'touch /data/mmaps/stale; rm /data/calls.log'
  extract -e FORCE=1 >/dev/null 2>&1
  assert_eq "$(data_sh 'cut -d" " -f1 /data/calls.log' | tr '\n' ' ')" "mapextractor vmap4extractor vmap4assembler mmaps_generator "
  data_sh '! test -e /data/mmaps/stale'
}

test_extract_no_client() {
  WOW="$(mktemp -d)"
  chmod 755 "$WOW"
  local out rc=0
  out="$(extract 2>&1)" || rc=$?
  ((rc != 0)) || { echo "run should fail" >&2; return 1; }
  assert_contains "$out" WOW_CLIENT_DIR
}

main() {
  local tests=("$@") t out rc
  if ((${#tests[@]} == 0)); then
    mapfile -t tests < <(sed -nE 's/^(test_[A-Za-z0-9_]+)\(\).*/\1/p' "${BASH_SOURCE[0]}")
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
