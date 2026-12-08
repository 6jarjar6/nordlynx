#!/usr/bin/env bash
# Tests for root/etc/lib/wg_age.sh — the fail-closed handshake-age parser
# used by BOTH the post-connect watchdog and the image HEALTHCHECK.
#
# Strategy: a fake `wg` on PATH emits controlled `latest-handshakes` output,
# so the parser is exercised without a real WireGuard interface.
#
# Each test builds its fake wg output into a variable FIRST (no nested command
# substitution), then calls run_age with it — this keeps the quoting simple.
#
# Run:  bash tests/test_wg_age.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WG_AGE="$REPO_ROOT/root/etc/lib/wg_age.sh"
export PATH="$SCRIPT_DIR/fake_bin:$PATH"

pass=*** fail=0

# Exact-match assertion.
check() {
  local desc="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    pass=*** echo "ok   - $desc"
  else
    fail=$((fail + 1))
    echo "FAIL - $desc"
    echo "       expected: [$expected]"
    echo "       actual:   [$actual]"
  fi
}

# Tolerance assertion for time-dependent values (the script reads its own
# `date +%s`, so a test-computed expectation can drift by a second or two).
check_approx() {
  local desc="$1" expected="$2" actual="$3" tol="${4:-3}"
  if [ -z "$actual" ]; then
    fail=$((fail + 1)); echo "FAIL - $desc (empty output)"; return
  fi
  local diff=$(( actual > expected ? actual - expected : expected - actual ))
  if [ "$diff" -le "$tol" ]; then
    pass=*** echo "ok   - $desc (got $actual, expected ~$expected)"
  else
    fail=$((fail + 1))
    echo "FAIL - $desc"
    echo "       expected: ~$expected (±$tol)"
    echo "       actual:   $actual"
  fi
}

# Run wg_age.sh with a given fake wg output (already-built string) and args.
run_age() {
  local out="$1"; shift
  FAKE_WG_OUTPUT="$out" sh "$WG_AGE" "$@"
}

# Precompute all time-dependent values so no arithmetic happens inline.
NOW=$(date +%s)
EPOCH_3600=$((NOW - 3600))
EPOCH_30=$((NOW - 30))
EPOCH_60=$((NOW - 60))
EPOCH_FUTURE=$((NOW + 100))
STALE=$((NOW - 500))
FRESH=$((NOW - 10))

echo "== human-readable duration format (older wireguard-tools) =="
out=$(printf 'peer1\t%s' '1 hour ago');      check "1 hour ago -> 3600" "3600" "$(run_age "$out")"
out=$(printf 'peer1\t%s' '30 seconds ago');  check "30 seconds ago -> 30" "30" "$(run_age "$out")"
out=$(printf 'peer1\t%s' '2 days ago');      check "2 days ago -> 172800" "172800" "$(run_age "$out")"
out=$(printf 'peer1\t%s' 'never');           check "never -> 999999999" "999999999" "$(run_age "$out")"
out=$(printf 'peer1\t%s' '5 mins ago');      check "5 mins ago -> 300" "300" "$(run_age "$out")"

echo "== epoch format (newer wireguard-tools 1.0.20260223+) =="
out=$(printf 'peer1\t%s' '0');               check "epoch 0 (never) -> 999999999" "999999999" "$(run_age "$out")"
out=$(printf 'peer1\t%s' "$EPOCH_3600");     check_approx "epoch now-3600 -> ~3600" "3600" "$(run_age "$out")" 5
out=$(printf 'peer1\t%s' "$EPOCH_30");       check_approx "epoch now-30 -> ~30" "30" "$(run_age "$out")" 5
out=$(printf 'peer1\t%s' "$EPOCH_FUTURE");   check "future epoch clamped -> 0" "0" "$(run_age "$out")"

echo "== epoch vs duration disambiguation =="
# A 10-digit token must be read as an epoch, not a duration.
out=$(printf 'peer1\t%s' "$EPOCH_60");       check_approx "10-digit token treated as epoch" "60" "$(run_age "$out")" 5

echo "== oldest-peer selection (conservative) =="
# One fresh peer must not mask a stale one; the OLDEST (max age) wins.
out=$(printf 'peer1\t%s\npeer2\t%s' "$FRESH" "$STALE")
check_approx "oldest of {fresh, stale} -> stale age" "500" "$(run_age "$out")" 5
out=$(printf 'peer1\t%s\npeer2\t%s' "$STALE" "$FRESH")
check_approx "oldest of {stale, fresh} -> stale age" "500" "$(run_age "$out")" 5

echo "== fail-closed: empty output on failure =="
# wg errors (missing interface) -> nothing printed -> consumers treat as dead.
out=$(FAKE_WG_FAIL=1 sh "$WG_AGE");          check "wg error -> empty output" "" "$out"
# wg returns no peers -> nothing printed.
out=$(run_age "");                           check "no peers -> empty output" "" "$out"

echo "== --iface argument =="
# Should not crash and should still parse (fake wg ignores the iface name).
out=$(printf 'peer1\t%s' '1 hour ago');      check "--iface wg1 still parses" "3600" "$(run_age "$out" --iface wg1)"

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ] || exit 1