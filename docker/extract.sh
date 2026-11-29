#!/usr/bin/env bash
# Extract client data from /wow into /data, one resumable step at a time.
set -euo pipefail
# shellcheck source=docker/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BIN="${TC_BIN_DIR:-/opt/trinitycore/bin}"
cd /data

[[ -d /wow/Data ]] || die "WOW_CLIENT_DIR in .env must point to your WoW 3.3.5a folder (the one containing Data/)"

if [[ "${FORCE:-0}" == 1 ]]; then
  log "FORCE=1: removing all extracted data."
  rm -rf /data/.done-* dbc maps Cameras Buildings vmaps mmaps
fi
if [[ "${SKIP_MMAPS:-0}" != 1 && ! -e /data/.done-mmaps ]]; then
  log "Warning: the mmaps step can take hours. Set SKIP_MMAPS=1 to skip it."
fi

# step <name> <clean dirs> <output dirs> <command...>
step() {
  local name=$1 clean=$2 outs=$3 d start
  shift 3
  if [[ -e "/data/.done-$name" ]]; then
    log "Step $name is already done; skipping."
    return 0
  fi
  log "Step $name: starting."
  start=$SECONDS
  # shellcheck disable=SC2086  # the lists are space-separated names
  { [[ -z "$clean" ]] || rm -rf $clean; }
  "$@" </dev/null
  for d in $outs; do
    [[ -n "$(ls -A "$d" 2>/dev/null)" ]] || die "$name produced no output; see the messages above"
  done
  touch "/data/.done-$name"
  log "Step $name: done in $((SECONDS - start)) s."
}

step maps "dbc maps Cameras" "dbc maps" "$BIN/mapextractor" -i /wow -o /data
step vmaps-extract "Buildings" "Buildings" "$BIN/vmap4extractor" -d /wow
assemble() { mkdir -p vmaps && "$BIN/vmap4assembler" Buildings vmaps; }
step vmaps-assemble "vmaps" "vmaps" assemble
rm -rf Buildings
if [[ "${SKIP_MMAPS:-0}" != 1 ]]; then
  # Keeps existing tiles: the generator skips finished ones.
  step mmaps "" "mmaps" "$BIN/mmaps_generator" --threads "$(nproc)"
fi
log "Extraction finished."
