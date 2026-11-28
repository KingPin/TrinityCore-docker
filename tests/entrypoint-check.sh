#!/usr/bin/env bash
# shellcheck disable=SC2329 # test functions are called indirectly by check
set -euo pipefail

IMAGE="${IMAGE:-trinitycore:test}"
fail=0

check() {
  if "$1"; then echo "PASS $1"; else echo "FAIL $1"; fail=1; fi
}

test_worldserver_no_data() {
  local out rc=0
  out=$(docker run --rm "$IMAGE" worldserver 2>&1) || rc=$?
  [[ $rc -eq 1 && $out == *"No client data. Run: docker compose run --rm extract"* ]]
}

test_privilege_drop() {
  [[ $(docker run --rm "$IMAGE" id -u) == 1000 ]] &&
    [[ $(docker run --rm -e PUID=1234 -e PGID=1234 "$IMAGE" id -u) == 1234 ]]
}

test_revision_env() {
  local want got
  want=$(docker run --rm --entrypoint cut "$IMAGE" -d' ' -f1 /opt/trinitycore/REVISION)
  got=$(docker run --rm "$IMAGE" sh -c 'echo $TC_IMAGE_REVISION')
  [[ ${#want} -eq 40 && $got == "$want" ]]
}

test_chown_root_owned_mount() {
  local dir owner
  dir=$(mktemp -d)
  docker run --rm -e PUID=1234 -e PGID=1234 -v "$dir:/backups" "$IMAGE" true
  owner=$(stat -c %u "$dir")
  # the dir is now owned by uid 1234, so remove it through the container
  docker run --rm --entrypoint rm -v "$dir:/backups" "$IMAGE" -rf /backups/. 2>/dev/null || true
  rmdir "$dir" 2>/dev/null || true
  [[ $owner == 1234 ]]
}

for t in test_worldserver_no_data test_privilege_drop test_revision_env test_chown_root_owned_mount; do
  check "$t"
done
exit "$fail"
