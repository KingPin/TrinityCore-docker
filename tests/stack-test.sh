#!/usr/bin/env bash
# Usage: tests/stack-test.sh [test_name ...]   (default: every test_* function, in file order)
# shellcheck disable=SC2329  # test_* and helpers are called indirectly
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
export TC_IMAGE="${TC_IMAGE:-trinitycore}"
export TC_IMAGE_TAG="${TC_IMAGE_TAG:-test}"
BACKUP_DIR="$(mktemp -d)"
export BACKUP_DIR
FAILED=0

compose() { docker compose -p tc-test --env-file tests/test.env "$@"; }
sql_as_root() { compose exec -T db mariadb -uroot -p"$(grep '^DB_ROOT_PASSWORD=' tests/test.env | cut -d= -f2-)" -N -B -e "$1"; }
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
