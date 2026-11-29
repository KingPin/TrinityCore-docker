#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/build/tc-account"
REF="$ROOT/tests/srp6_ref.py"
FAILED=0
RC=0
OUT=""
ERR=""

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; FAILED=1; }

# run_bin <user> <password> [salt]: the password goes on stdin; sets RC, OUT (stdout), ERR (stderr)
run_bin() {
  local errf user="$1" pass="$2"
  shift 2
  errf="$(mktemp)"
  OUT="$(printf '%s\n' "$pass" | "$BIN" "$user" "$@" 2>"$errf")" && RC=0 || RC=$?
  ERR="$(cat "$errf")"
  rm -f "$errf"
}

ZERO_SALT="$(printf '00%.0s' {1..32})"
SEQ_SALT="$(printf '%02x' {1..32} | tr -d '\n')"

if ! cc_out="$(mkdir -p "$ROOT/build" && cc -O2 -o "$BIN" "$ROOT/docker/tc-account.c" -lcrypto 2>&1)"; then
  fail build "cc failed: $cc_out"
  exit 1
fi

test_tc_account_matches_reference() {
  local vectors=(
    "admin|secret|$ZERO_SALT"
    "ADMIN|SECRET|$ZERO_SALT"
    "Gm1|p@ss w0rd|$SEQ_SALT"
  )
  local v user pass salt c_out py_out bad=""
  for v in "${vectors[@]}"; do
    IFS='|' read -r user pass salt <<<"$v"
    run_bin "$user" "$pass" "$salt"
    c_out="$OUT"
    py_out="$(python3 "$REF" "$user" "$pass" "$salt")"
    if [[ "$RC" -ne 0 || "$c_out" != "$py_out" ]]; then
      bad+=" [$user|$pass: C='$c_out' py='$py_out' rc=$RC]"
    fi
  done
  if [[ -z "$bad" ]]; then pass test_tc_account_matches_reference; else fail test_tc_account_matches_reference "$bad"; fi
}

test_tc_account_case_folding() {
  run_bin admin secret "$ZERO_SALT"
  local lower="$OUT" lower_rc="$RC"
  run_bin ADMIN SECRET "$ZERO_SALT"
  local upper="$OUT"
  if [[ "$lower_rc" -eq 0 && "$RC" -eq 0 && -n "$lower" && "$lower" == "$upper" ]]; then
    pass test_tc_account_case_folding
  else
    fail test_tc_account_case_folding "lower='$lower' upper='$upper' rc=$RC"
  fi
}

test_tc_account_random_salt() {
  local re='^[0-9A-F]{64} [0-9A-F]{64}$'
  run_bin admin secret; local first="$OUT" rc1="$RC"
  run_bin admin secret; local second="$OUT" rc2="$RC"
  if [[ "$rc1" -ne 0 || "$rc2" -ne 0 ]]; then
    fail test_tc_account_random_salt "exit codes $rc1 $rc2 ($ERR)"
  elif [[ ! "$first" =~ $re || ! "$second" =~ $re ]]; then
    fail test_tc_account_random_salt "bad format: '$first' '$second'"
  elif [[ "${first%% *}" == "${second%% *}" ]]; then
    fail test_tc_account_random_salt "salts equal: ${first%% *}"
  else
    pass test_tc_account_random_salt
  fi
}

test_tc_account_rejects_bad_input() {
  local bad=""
  local cases=(
    "a b|secret"
    "x';--|secret"
    "abcdefghijklmnopq|secret"
    "admin|abcdefghijklmnopq"
    "|secret"
    "admin|"
  )
  local c user pass
  for c in "${cases[@]}"; do
    user="${c%%|*}"
    pass="${c#*|}"
    run_bin "$user" "$pass"
    if [[ "$RC" -ne 2 || -z "$ERR" ]]; then
      bad+=" [user='$user' pass='$pass' rc=$RC]"
    fi
  done
  run_bin admin secret "zz"
  if [[ "$RC" -ne 2 || -z "$ERR" ]]; then bad+=" [bad salt rc=$RC]"; fi
  if [[ -z "$bad" ]]; then pass test_tc_account_rejects_bad_input; else fail test_tc_account_rejects_bad_input "$bad"; fi
}

test_tc_account_matches_reference
test_tc_account_case_folding
test_tc_account_random_salt
test_tc_account_rejects_bad_input

exit "$FAILED"
