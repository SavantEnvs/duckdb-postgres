#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Known-answer tests of the postgres_scanner extension's offline entry points, run through
# mayhem/pg_sql (built by mayhem/build.sh with the extension linked in; a neutered binary produces no
# output, so every assertion below fails).
DUCK="$SRC/pg_sql"
[ -x "$DUCK" ] || { echo "missing $DUCK: mayhem/build.sh did not build it" >&2; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/pgtest.XXXXXX"); trap 'rm -rf "$T"' EXIT
passed=0; failed=0

q() { "$DUCK" "$1" 2>&1; }
check() {  # check <name> <expected> <actual>
  if [ "$2" = "$3" ]; then passed=$((passed+1)); echo "ok   $1"
  else failed=$((failed+1)); echo "FAIL $1: expected [$2] got [$3]"; fi
}
check_contains() {  # check_contains <name> <needle> <actual>
  case "$3" in *"$2"*) passed=$((passed+1)); echo "ok   $1";; *) failed=$((failed+1)); echo "FAIL $1: [$3] lacks [$2]";; esac
}

PYTHONDONTWRITEBYTECODE=1 python3 -I - "$T" <<'PY'
import os, sys
sys.path.insert(0, os.path.join(os.environ["SRC"], "mayhem"))
from pgcopy import *
t = sys.argv[1]
w = lambda n, rows: open(os.path.join(t, n), "wb").write(pgcopy(rows))
# NUMERIC 123.45 / -0.0001
w("num.bin", [[numeric([123, 4500], 0, 0, 4)], [numeric([1], -1, 0x4000, 4)]])
w("ints.bin", [[i32(42), b"hello"], [i32(-7), None]])
# timestamps: 2000-01-01 00:00:01 and one far beyond DuckDB's range
w("ts.bin", [[i64(1_000_000)]])
w("tsbad.bin", [[i64(2**63 - 2)]])
# numeric whose ndigits exceeds the payload
w("numbad.bin", [[i16(500) + i16(0) + i16(0) + i16(2)]])
w("arr.bin", [[array1d(20, [i64(1), i64(2), None])]])
PY

check numeric_decimal "123.4500
-0.0001" "$(q "SELECT * FROM read_postgres_binary('$T/num.bin', columns={d:'DECIMAL(18,4)'})")"
check int_varchar_rows "42,hello
-7," "$(q "SELECT * FROM read_postgres_binary('$T/ints.bin', columns={i:'INTEGER', t:'VARCHAR'})")"
check timestamp "2000-01-01 00:00:01" "$(q "SELECT * FROM read_postgres_binary('$T/ts.bin', columns={t:'TIMESTAMP'})")"
check bigint_list "[1, 2, NULL]" "$(q "SELECT * FROM read_postgres_binary('$T/arr.bin', columns={l:'BIGINT[]'})")"
check_contains timestamp_out_of_range "out of range" "$(q "SELECT * FROM read_postgres_binary('$T/tsbad.bin', columns={t:'TIMESTAMP'})")"
check_contains numeric_truncated "Error" "$(q "SELECT * FROM read_postgres_binary('$T/numbad.bin', columns={d:'DECIMAL(18,3)'})")"
# round trip through the extension's own writer
q "COPY (SELECT 12345.678::DECIMAL(18,3) AS d, TIMESTAMP '2024-02-29 12:34:56' AS t, 'abc' AS s, [1,2,3] AS l) TO '$T/rt.bin' (FORMAT postgres_binary)" >/dev/null
check roundtrip "12345.678,2024-02-29 12:34:56,abc,[1, 2, 3]" "$(q "SELECT * FROM read_postgres_binary('$T/rt.bin', columns={d:'DECIMAL(18,3)', t:'TIMESTAMP', s:'VARCHAR', l:'INTEGER[]'})")"
check hstore_get "2" "$(q "SELECT postgres_hstore_get('a=>1, b=>2', 'b')")"
check hstore_json '{"a": "1", "b": null}' "$(q "SELECT postgres_hstore_to_json('a=>1, b=>NULL')")"

emit_ctrf "pg-known-answer" "$passed" "$failed" 0
