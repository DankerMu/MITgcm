#!/usr/bin/env bash
# scripts/test-guardrails.sh — proves each wired guard works in both directions:
# it accepts a clean tree, and it rejects one synthetic violation while naming it.
# A guard that crashes also exits non-zero, so every rejection is matched against
# a substring of the guard's own message.
#
# Runs in a throwaway git repository holding copies of the on-disk Makefile,
# constraints.yaml, hooks and scripts, so it tests the working tree as it is
# (committed or not) and never asserts against live-repo state. Guards are
# invoked through `make`, the same entry path the hooks and CI use.
# bash 3.2 compatible. Starts no background process, so there is nothing to reap.
set -u

repo_root="$(git rev-parse --show-toplevel)" || exit 1
tmp="$(mktemp -d "${TMPDIR:-/tmp}/guardrails.XXXXXX")" || exit 1
trap 'rm -rf "$tmp"' EXIT
fx="$tmp/repo"

pass=0
fail=0

# expect_accept NAME CMD... — the command must exit zero.
expect_accept() {
  name="$1"
  shift
  out=$("$@" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "PASS  $name — accepted"
    pass=$((pass + 1))
  else
    echo "FAIL  $name — REJECTED legal input (exit $rc):"
    printf '%s\n' "$out" | sed 's/^/        /'
    fail=$((fail + 1))
  fi
}

# expect_reject NAME REASON CMD... — the command must exit non-zero AND print
# REASON. Exit 126/127 means the guard is not runnable, which is a failure.
expect_reject() {
  name="$1"
  reason="$2"
  shift 2
  out=$("$@" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "FAIL  $name — ACCEPTED the violation (phantom enforcement)"
    fail=$((fail + 1))
  elif [ "$rc" -eq 126 ] || [ "$rc" -eq 127 ]; then
    echo "FAIL  $name — guard not runnable (exit $rc)"
    fail=$((fail + 1))
  elif ! printf '%s\n' "$out" | grep -qF -- "$reason"; then
    echo "FAIL  $name — exited $rc without naming \"$reason\" (crash, not rejection):"
    printf '%s\n' "$out" | sed 's/^/        /'
    fail=$((fail + 1))
  else
    echo "PASS  $name — rejected and named it (exit $rc)"
    pass=$((pass + 1))
  fi
}

# rewrite_constraint REGEX REPLACEMENT — edit one line of the fixture's
# constraints.yaml; aborts unless exactly one line matched.
rewrite_constraint() {
  python3 - "$1" "$2" <<'PY' || { echo "FATAL: could not rewrite the fixture's constraints.yaml" >&2; exit 1; }
import pathlib, re, sys
path = pathlib.Path("constraints.yaml")
text, count = re.subn(sys.argv[1], sys.argv[2], path.read_text(encoding="utf-8"), flags=re.M)
if count != 1:
    sys.exit(f"pattern {sys.argv[1]!r} matched {count} lines")
path.write_text(text, encoding="utf-8")
PY
}

repeat_lines() {
  awk -v n="$1" -v line="$2" 'BEGIN { for (i = 0; i < n; i++) print line }'
}

# ── Fixture ────────────────────────────────────────────────────
mkdir -p "$fx" && cd "$fx" || exit 1
git init --quiet . || exit 1
git config user.name "guardrail self-test"
git config user.email "self-test@example.invalid"
git config commit.gpgsign false
mkdir -p model/src eesupp/src pkg/demo verification/exp1/results
printf '      SUBROUTINE DEMO\n      END\n' > model/src/demo.F
printf '      SUBROUTINE EEDEMO\n      END\n' > eesupp/src/eedemo.F
printf '      SUBROUTINE PKGDEMO\n      END\n' > pkg/demo/pkgdemo.F
echo "reference output" > verification/exp1/results/output.txt
mkdir -p verification/exp1/code && echo "C     fixture" > verification/exp1/code/SIZE.h
cp -R "$repo_root/scripts" "$repo_root/.git-hooks" .
cp "$repo_root/Makefile" "$repo_root/constraints.yaml" "$repo_root/.clang-format" .
git add -A && git commit --quiet -m "chore: fixture base" || { echo "FATAL: fixture commit failed" >&2; exit 1; }
rewrite_constraint '^    pin: .*$' "    pin: \"$(git rev-parse HEAD)\""
rewrite_constraint '^    size_violations: .*$' '    size_violations: 0'
git commit --quiet -am "chore: point the fixture at its own pin" || exit 1

# ── 0. Clean tree, then a clean C++ file ───────────────────────
expect_accept "all guards (clean tree, no C++ yet)" make -s check
mkdir -p cxx/src
printf 'int add(int a, int b) { return a + b; }\n\nint main() { return add(1, 2); }\n' > cxx/src/clean.cpp
expect_accept "format --fix (rewrites in place)" make -s fmt
expect_accept "all guards (clean tree with a legal C++ file)" make -s check

# ── 1. Constraint reader ───────────────────────────────────────
expect_accept "constraint reader (existing key)" \
  python3 scripts/guards/constraint.py size_limits.max_file_lines.value
expect_reject "constraint reader (missing key fails closed)" "path not found" \
  python3 scripts/guards/constraint.py size_limits.no_such_limit.value

# ── 2. Naming and scratchpad ───────────────────────────────────
echo "int v2() { return 2; }" > cxx/src/grid_v2.cpp
git add cxx/src/grid_v2.cpp
expect_reject "naming, staged (cxx/src/grid_v2.cpp)" "forbidden naming suffix" make -s naming-staged
expect_reject "naming, since pin (cxx/src/grid_v2.cpp)" "forbidden naming suffix" make -s naming
git reset --quiet -- cxx/src/grid_v2.cpp && rm -f cxx/src/grid_v2.cpp

mkdir -p scratch && echo "note" > scratch/note.txt
git add scratch/note.txt
expect_reject "scratchpad (scratch/note.txt)" "scratchpad directory" make -s naming-staged
git reset --quiet -- scratch/note.txt && rm -rf scratch

printf '      SUBROUTINE DEMO_FINAL\n      END\n' > pkg/demo/demo_final.F
git add pkg/demo/demo_final.F
expect_accept "naming skips upstream-owned roots (pkg/demo/demo_final.F)" make -s naming-staged
git reset --quiet -- pkg/demo/demo_final.F && rm -f pkg/demo/demo_final.F

# ── 3. Size ────────────────────────────────────────────────────
repeat_lines 801 "// filler" > cxx/src/big.cpp
expect_reject "size (801-line file)" "exceeds" make -s size
rm -f cxx/src/big.cpp

# ── 4. Complexity ──────────────────────────────────────────────
{
  echo "int branchy(int a) {"
  echo "  int s = 0;"
  repeat_lines 16 "  if (a > s) { s += a; }"
  echo "  return s;"
  echo "}"
} > cxx/src/branchy.cpp
expect_reject "complexity (17 branches in one function)" "cyclomatic complexity" make -s complexity
rm -f cxx/src/branchy.cpp

# ── 5. Duplicate code ──────────────────────────────────────────
for copy in first second; do
  {
    echo "int ${copy}_sum(int a) {"
    echo "  int s = 0;"
    echo "  for (int i = 0; i < a; ++i) { if (i % 2) s += i; else s -= i; }"
    echo "  for (int i = 0; i < a; ++i) { if (i % 3) s += i; else s -= i; }"
    echo "  for (int i = 0; i < a; ++i) { if (i % 5) s += i; else s -= i; }"
    echo "  for (int i = 0; i < a; ++i) { if (i % 7) s += i; else s -= i; }"
    echo "  return s;"
    echo "}"
  } > "cxx/src/dup_$copy.cpp"
done
expect_reject "duplicate code (two copies of one function)" "duplicate rate" make -s duplicate-code
rm -f cxx/src/dup_first.cpp cxx/src/dup_second.cpp

# ── 6. Dead code ───────────────────────────────────────────────
echo "int never_called(int a) { return a; }" > cxx/src/unused.cpp
expect_reject "dead code (unused function)" "never used" make -s dead-code
rm -f cxx/src/unused.cpp

# ── 7. Static analysis ─────────────────────────────────────────
printf 'int broken() {\n  int values[2] = {0, 0};\n  return values[5];\n}\n\nint use() { return broken(); }\n' > cxx/src/broken.cpp
expect_reject "static analysis (out-of-bounds index)" "arrayIndexOutOfBounds" make -s static
rm -f cxx/src/broken.cpp

# ── 8. Format ──────────────────────────────────────────────────
echo "int   ugly( ){return 1;}" > cxx/src/ugly.cpp
expect_reject "format (unformatted file)" "not formatted" make -s fmt-check
rm -f cxx/src/ugly.cpp

# ── 9. Tool missing fails loud ─────────────────────────────────
expect_reject "complexity without uvx on PATH (fails loud, never passes)" "required tool" \
  env PATH=/usr/bin:/bin bash scripts/guards/check-complexity.sh

# ── 10. Frozen oracle paths ────────────────────────────────────
echo "      CONTINUE" >> model/src/demo.F
expect_reject "frozen (edited kernel file)" "differ from the oracle pin" make -s frozen
git checkout --quiet -- model/src/demo.F

echo "changed reference" > verification/exp1/results/output.txt
expect_reject "frozen (edited reference output)" "differ from the oracle pin" make -s frozen
git checkout --quiet -- verification/exp1/results/output.txt

printf '      SUBROUTINE GLUE\n      END\n' > pkg/demo/glue.F
expect_reject "frozen (new untracked kernel file)" "pkg/demo/glue.F" make -s frozen
rewrite_constraint '^    interop_allowlist: \[\]$' '    interop_allowlist: [pkg/demo/glue.F]'
expect_accept "frozen (allowlisted interop file)" make -s frozen
rm -f pkg/demo/glue.F
expect_reject "frozen (stale allowlist entry)" "allowlisted but missing" make -s frozen
git checkout --quiet -- constraints.yaml

# ── 11. Legacy size baseline ───────────────────────────────────
repeat_lines 801 "C     filler" > model/src/huge.F
git add model/src/huge.F
expect_reject "baseline (new oversized legacy file)" "expected \"0\", got \"1\"" make -s baseline
git reset --quiet -- model/src/huge.F && rm -f model/src/huge.F

# ── 12. Commit message ─────────────────────────────────────────
echo "bad message" > "$tmp/msg-bad"
echo "fix(oracle): compare pickup files" > "$tmp/msg-good"
echo "Merge remote-tracking branch 'upstream/master'" > "$tmp/msg-merge"
expect_reject "commit-msg (\"bad message\")" "Conventional Commits" bash .git-hooks/commit-msg "$tmp/msg-bad"
expect_accept "commit-msg (conventional subject)" bash .git-hooks/commit-msg "$tmp/msg-good"
expect_accept "commit-msg (merge subject)" bash .git-hooks/commit-msg "$tmp/msg-merge"

# ── 13. Secrets ────────────────────────────────────────────────
# Assembled at run time from two harmless halves, so this script itself holds
# nothing a secret scanner would flag.
part_a="ghp_"
part_b="k3J9sLq7Zx2Vb8Nn4Tm6Yc1Wd5Rf0HgPuEaB"
printf '// %s%s\n' "$part_a" "$part_b" > cxx/src/leak.cpp
git add cxx/src/leak.cpp
expect_reject "secrets (credential-shaped string staged)" "leaks found" make -s secrets-staged
git reset --quiet -- cxx/src/leak.cpp && rm -f cxx/src/leak.cpp

# ── 14. Comparator ─────────────────────────────────────────────
make_run() {
  mkdir -p "$1"
  {
    echo "(PID.TID 0000.0001) // Build date: $2"
    echo "(PID.TID 0000.0001) %MON dynstat_eta_max              =   1.2345678901234E-01"
    echo "(PID.TID 0000.0001) %MON dynstat_eta_min              =  -1.2345678901234E-01"
    echo "(PID.TID 0000.0001)     Wall clock time:   $2"
  } > "$1/output.txt"
  printf 'STATEBYTES-0123456789' > "$1/Eta.0000000010.001.001.data"
  echo " nDims = [   2 ];" > "$1/Eta.0000000010.001.001.meta"
  echo "warnings" > "$1/STDERR.0000"
  ln -s /dev/null "$1/input.bin"
}
compare="python3 scripts/oracle/compare-runs.py"
make_run "$tmp/ref" "run one"
make_run "$tmp/cand" "run two"
expect_accept "compare (identical state, different timing lines)" $compare "$tmp/ref" "$tmp/cand"

sed 's/1.2345678901234E-01$/1.2345678901235E-01/' "$tmp/ref/output.txt" > "$tmp/cand/output.txt"
expect_reject "compare (last digit of a monitor line)" "monitor line 1 differs" $compare "$tmp/ref" "$tmp/cand"
rm -rf "$tmp/cand" && make_run "$tmp/cand" "run two"

printf 'STATEBYTES-0123456780' > "$tmp/cand/Eta.0000000010.001.001.data"
expect_reject "compare (one byte of a state file)" "differs byte-for-byte" $compare "$tmp/ref" "$tmp/cand"
rm -rf "$tmp/cand" && make_run "$tmp/cand" "run two"

rm -f "$tmp/cand/Eta.0000000010.001.001.meta"
expect_reject "compare (state file missing)" "missing from the candidate run" $compare "$tmp/ref" "$tmp/cand"
rm -rf "$tmp/cand" && make_run "$tmp/cand" "run two"

echo "netcdf" > "$tmp/cand/diag.nc"
expect_reject "compare (unknown output type fails closed)" "unrecognized output files" $compare "$tmp/ref" "$tmp/cand"
rm -rf "$tmp/cand" && make_run "$tmp/cand" "run two"

mkdir "$tmp/cand/mnc_test_0001"
expect_reject "compare (output subdirectory fails closed)" "mnc_test_0001/" $compare "$tmp/ref" "$tmp/cand"
rm -rf "$tmp/cand" && make_run "$tmp/cand" "run two"

grep -v '%MON' "$tmp/ref/output.txt" > "$tmp/ref/output.tmp" && mv "$tmp/ref/output.tmp" "$tmp/ref/output.txt"
expect_reject "compare (reference without monitor lines)" "nothing would be compared" $compare "$tmp/ref" "$tmp/cand"

# ── 15. Oracle driver configuration ────────────────────────────
expect_reject "oracle driver without connection settings (fails loud)" "MITGCM_HPC_HOST is not set" \
  env -u MITGCM_HPC_HOST -u MITGCM_HPC_DIR bash scripts/oracle/hpc.sh compare

# With settings present, the driver must pass every local validation (pin,
# experiment, genmake2 flags as constraints.yaml holds them) and stop only at
# the host, which does not exist: `.invalid` never resolves.
expect_reject "oracle driver passes local validation, stops at the unreachable host" "cannot reach" \
  env MITGCM_HPC_HOST=unreachable.invalid MITGCM_HPC_DIR=/nowhere bash scripts/oracle/hpc.sh compare exp1

# ── 16. Every violation is gone again ──────────────────────────
expect_accept "all guards (clean tree after the violations were removed)" make -s check

echo
echo "guardrail self-test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
