#!/usr/bin/env bash
# shellcheck disable=SC2329 # test functions are called indirectly by check
set -euo pipefail

TEST_IMAGE="${TEST_IMAGE:-trinitycore:test}"
fail=0

check() {
  if "$1"; then echo "PASS $1"; else echo "FAIL $1"; fail=1; fi
}

test_worldserver_no_data() {
  local out rc=0
  out=$(docker run --rm "$TEST_IMAGE" worldserver 2>&1) || rc=$?
  [[ $rc -eq 1 && $out == *"No client data. Run: docker compose run --rm extract"* ]]
}

test_worldserver_readonly_empty_volume() {
  local vol="tc-entrypoint-check-$$" out rc=0
  docker volume create "$vol" >/dev/null
  out=$(docker run --rm -v "$vol:/data:ro" "$TEST_IMAGE" worldserver 2>&1) || rc=$?
  docker volume rm "$vol" >/dev/null
  [[ $rc -eq 1 && $out == *"No client data. Run: docker compose run --rm extract"* ]]
}

test_privilege_drop() {
  [[ $(docker run --rm "$TEST_IMAGE" id -u) == 1000 ]] &&
    [[ $(docker run --rm -e PUID=1234 -e PGID=1234 "$TEST_IMAGE" id -u) == 1234 ]]
}

test_revision_env() {
  local want got
  want=$(docker run --rm --entrypoint cut "$TEST_IMAGE" -d' ' -f1 /opt/trinitycore/REVISION)
  got=$(docker run --rm "$TEST_IMAGE" sh -c 'echo $TC_IMAGE_REVISION')
  [[ ${#want} -eq 40 && $got == "$want" ]]
}

test_chown_root_owned_mount() {
  local base owner
  base=$(mktemp -d)
  # create a genuinely root-owned subdir through a root container
  docker run --rm --entrypoint mkdir -v "$base:/x" "$TEST_IMAGE" /x/b
  docker run --rm -e PUID=1234 -e PGID=1234 -v "$base/b:/backups" "$TEST_IMAGE" true
  owner=$(stat -c %u "$base/b")
  # root cleans up, since the subdir is not owned by the host user
  docker run --rm --entrypoint rm -v "$base:/x" "$TEST_IMAGE" -rf /x/b
  rmdir "$base"
  [[ $owner == 1234 ]]
}

test_chown_nested_root_file() {
  local base owner
  base=$(mktemp -d)
  # top directory already owned by PUID, one file inside owned by root
  docker run --rm --entrypoint sh -v "$base:/x" "$TEST_IMAGE" -c 'mkdir /x/b && touch /x/b/f && chown 1234:1234 /x/b'
  docker run --rm -e PUID=1234 -e PGID=1234 -v "$base/b:/backups" "$TEST_IMAGE" true
  owner=$(stat -c %u "$base/b/f")
  docker run --rm --entrypoint rm -v "$base:/x" "$TEST_IMAGE" -rf /x/b
  rmdir "$base"
  [[ $owner == 1234 ]]
}

test_rejects_root_puid() {
  local out rc=0
  out=$(docker run --rm -e PUID=0 "$TEST_IMAGE" id -u 2>&1) || rc=$?
  [[ $rc -ne 0 && $out == *PUID* ]]
}

test_no_mode_usage() {
  local out rc=0
  out=$(docker run --rm "$TEST_IMAGE" 2>&1) || rc=$?
  [[ $rc -ne 0 && $out == *Usage* ]]
}

for t in test_worldserver_no_data test_worldserver_readonly_empty_volume test_privilege_drop test_revision_env test_chown_root_owned_mount test_chown_nested_root_file test_rejects_root_puid test_no_mode_usage; do
  check "$t"
done
exit "$fail"
