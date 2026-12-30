#!/usr/bin/env bash
# Runnable example for regexaudit.
#
# Feeds examples/patterns.txt to the CLI via stdin and checks that the report
# contains both risky and safe verdicts. Exits 0 even though the CLI itself
# exits 1 (the CLI uses exit code 1 to signal "risky pattern found").
set -u

cd "$(dirname "$0")/.."

out="$(mktemp)"
errlog="$(mktemp)"

set +e
grep -v '^#' examples/patterns.txt \
  | moon run cmd/main --target wasm -- check --stdin >"$out" 2>"$errlog"
code=$?
set -e

echo "regexaudit example corpus (CLI exit code: $code)"
echo "=================================================="
cat "$out"
echo "=================================================="

if ! grep -q "Verdict: exponential" "$out"; then
  echo "FAIL: expected at least one exponential verdict" >&2
  cat "$errlog" >&2
  exit 1
fi

if ! grep -q "Verdict: safe" "$out"; then
  echo "FAIL: expected at least one safe verdict" >&2
  cat "$errlog" >&2
  exit 1
fi

if [ "$code" -ne 1 ]; then
  echo "FAIL: expected CLI exit code 1 for the sample corpus, got $code" >&2
  cat "$errlog" >&2
  exit 1
fi

rm -f "$out" "$errlog"
echo "OK: example corpus produced exponential and safe verdicts (exit code 1 as expected)"
