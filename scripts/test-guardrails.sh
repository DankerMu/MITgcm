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
# bash 3.2 compatible. Only the concurrent oracle job cases start background
# processes; whichever still run when this script exits are ended before $tmp goes.
set -u

repo_root="$(git rev-parse --show-toplevel)" || exit 1
tmp="$(mktemp -d "${TMPDIR:-/tmp}/guardrails.XXXXXX")" || exit 1
reap() {
  pids=$(jobs -p)
  # shellcheck disable=SC2086  # intended: one argument per process
  [ -z "$pids" ] || { kill $pids; wait $pids; } 2> /dev/null
  rm -rf "$tmp"
}
trap reap EXIT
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

# expect_exact NAME STATUS TEXTS CMD... — the command must exit with STATUS and
# print every line of TEXTS: as the entire output after "==", as a whole line
# after "=", else as a substring.
expect_exact() {
  name="$1" want_rc="$2" texts="$3"
  shift 3
  out=$("$@" 2>&1)
  rc=$?
  why=""
  [ "$rc" -eq "$want_rc" ] || why="exit $rc, expected $want_rc"
  while IFS= read -r text; do
    case "$text" in
      ==*) [ "$out" = "${text#==}" ] ;;
      =*) printf '%s\n' "$out" | grep -xF -- "${text#=}" ;;
      *) printf '%s\n' "$out" | grep -F -- "$text" ;;
    esac > /dev/null || why="$why; missing \"$text\""
  done <<< "$texts"
  if [ -z "$why" ]; then
    echo "PASS  $name (exit $rc)"
    pass=$((pass + 1))
  else
    echo "FAIL  $name — ${why#; }:"
    printf '%s\n' "$out" | sed 's/^/        /'
    fail=$((fail + 1))
  fi
}

# fixture_status — what git sees in the fixture, ignored files included.
fixture_status() {
  git -C "$fx" status --porcelain --untracked-files=all --ignored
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
cp "$repo_root/Makefile" "$repo_root/constraints.yaml" "$repo_root/.clang-format" "$repo_root/.gitignore" .
cp "$repo_root/.clang-tidy" . || exit 1
git add -A && git commit --quiet -m "chore: fixture base" || { echo "FATAL: fixture commit failed" >&2; exit 1; }
rewrite_constraint '^    pin: .*$' "    pin: \"$(git rev-parse HEAD)\""
rewrite_constraint '^    size_violations: .*$' '    size_violations: 0'
git commit --quiet -am "chore: point the fixture at its own pin" || exit 1

# ── 0. Clean tree, then a clean C++ file ───────────────────────
. "$repo_root/scripts/selftest/sweep-list.sh" || exit 1
. "$repo_root/scripts/selftest/missing-keys.sh" || exit 1
. "$repo_root/scripts/selftest/tidy.sh" || { echo "FATAL: the tidy cases did not run" >&2; exit 1; }
expect_accept "all guards (clean tree, no C++ yet)" make -s check
mkdir -p cxx/src cxx/test
printf 'int add(int a, int b) { return a + b; }\n\nint main() { return add(1, 2); }\n' > cxx/src/clean.cpp
echo "// The unit test of clean.cpp." > cxx/test/clean_test.cpp
expect_accept "format --fix (rewrites in place)" make -s fmt
expect_accept "all guards (clean tree with a legal C++ file)" make -s check

# ── 1. Constraint reader ───────────────────────────────────────
expect_accept "constraint reader (existing key)" \
  python3 scripts/guards/constraint.py size_limits.max_file_lines.value
expect_reject "constraint reader (missing key fails closed)" "path not found" \
  python3 scripts/guards/constraint.py size_limits.no_such_limit.value
guard_key_cases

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

. "$repo_root/scripts/selftest/source-layout.sh"
. "$repo_root/scripts/selftest/glue-shadow.sh" || exit 1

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
    echo "(PID.TID 0000.0001) // Build date:        Tue Nov 27 13:58:1${2} EST 2018"
    echo "(PID.TID 0000.0001) %MON dynstat_eta_max              =   1.2345678901234E-01"
    echo "(PID.TID 0000.0001) %MON dynstat_eta_min              =  -1.2345678901234E-01"
    echo "(PID.TID 0000.0001)     Wall clock time:   $2.5000000000000"
  } > "$1/output.txt"
  printf 'STATEBYTES-0123456789' > "$1/Eta.0000000010.001.001.data"
  echo " nDims = [   2 ];" > "$1/Eta.0000000010.001.001.meta"
  echo "warnings" > "$1/STDERR.0000"
  ln -s /dev/null "$1/input.bin"
}
compare="python3 scripts/oracle/compare-runs.py"
expect_compare() {
  expect_exact "compare: $1" "$2" "$3" env LC_ALL=C $compare single "$tmp/ref" "$tmp/cand"
}
make_run "$tmp/ref" 1
make_run "$tmp/cand" 2
expect_exact "compare: mode required" 2 "usage: compare-runs.py" $compare "$tmp/ref" "$tmp/cand"
expect_exact "compare: unknown mode" 2 "unsupported run mode" $compare other "$tmp/ref" "$tmp/cand"
expect_compare "identical state, different timing lines" 0 "=compare: 2 monitor lines and 4 files identical."
expect_exact "compare: mth reads output.txt" 0 "=compare: 2 monitor lines and 4 files identical." \
  $compare mth "$tmp/ref" "$tmp/cand"
ln -s "$tmp/ref" "$tmp/run-link"
expect_exact "compare: run root must be a directory" 2 "not a run directory" $compare single "$tmp/run-link" "$tmp/cand"

sed 's/1.2345678901234E-01$/1.2345678901235E-01/' "$tmp/ref/output.txt" > "$tmp/cand/output.txt"
expect_compare "last digit of a monitor line" 1 "output.txt  line 2 differs"
expect_exact "compare: mth monitor difference" 1 "output.txt  line 2 differs" $compare mth "$tmp/ref" "$tmp/cand"
cp "$tmp/ref/output.txt" "$tmp/cand/output.txt"
echo "%MON extra" >> "$tmp/cand/output.txt"
expect_compare "additional monitor line" 1 "output.txt  line 5 differs: expected <EOF>, got b'%MON extra"
cp "$tmp/ref/output.txt" "$tmp/cand/output.txt"
printf '%%MON value=\377\n' >> "$tmp/ref/output.txt"
printf '%%MON value=\376\n' >> "$tmp/cand/output.txt"
expect_compare "invalid bytes in a monitor line remain distinct" 1 "output.txt  line 5 differs"
rm -rf "$tmp/ref" && make_run "$tmp/ref" 1
rm -rf "$tmp/cand" && make_run "$tmp/cand" 2

printf 'STATEBYTES-0123456780' > "$tmp/cand/Eta.0000000010.001.001.data"
expect_compare "one byte of a state file" 1 "Eta.0000000010.001.001.data  file differs byte-for-byte"
expect_exact "compare: mth state difference" 1 "file differs byte-for-byte" $compare mth "$tmp/ref" "$tmp/cand"
rm -rf "$tmp/cand" && make_run "$tmp/cand" 2

rm -f "$tmp/cand/Eta.0000000010.001.001.meta"
expect_compare "state file missing" 1 "Eta.0000000010.001.001.meta  file missing from the candidate run"
rm -rf "$tmp/cand" && make_run "$tmp/cand" 2

echo "netcdf" > "$tmp/cand/diag.nc"
expect_compare "additional file" 1 "diag.nc  file missing from the reference run
1 differences): 4 files compared"
rm "$tmp/cand/diag.nc"
for side in ref cand; do
  mkdir -p "$tmp/$side/a/b"
  echo "$side" > "$tmp/$side/a/b/prepare_run.log"
  echo "$side" > "$tmp/$side/.gitignore"
  echo same > "$tmp/$side/a/b/网 格"
  echo other > "$tmp/$side/网 格"
done
mkdir "$tmp/cand/empty"
ln -s "$tmp/ref/a" "$tmp/cand/link"
ln -s nowhere "$tmp/ref/dangling"
touch "$tmp/ref/prepare_run.log" "$tmp/cand/a/.gitignore"
expect_compare "recursive counts exclude links, empty directories and two basenames" 0 \
  "=compare: 2 monitor lines and 6 files identical."
echo diff > "$tmp/cand/a/b/网 格"
expect_compare "subdirectory, same basename at root" 1 "a/b/网 格  file differs byte-for-byte"
rm "$tmp/cand/a/b/网 格"
ln -s "$tmp/ref/a/b/网 格" "$tmp/cand/a/b/网 格"
expect_compare "a symlink cannot stand in for a file" 1 "a/b/网 格  file missing from the candidate run"
rm -rf "$tmp/ref" "$tmp/cand"
make_run "$tmp/ref" 1
make_run "$tmp/cand" 2
mkdir "$tmp/ref/nest" "$tmp/cand/nest"
for file in diagnostics run.log scratch1 prepare_run.log.1 .gitignore.bak; do
  echo left > "$tmp/ref/$file"
  echo rite > "$tmp/cand/$file"
  expect_compare "$file" 1 "$file  file differs byte-for-byte"
  rm "$tmp/ref/$file" "$tmp/cand/$file"
done
. "$repo_root/scripts/selftest/oracle-streams.sh" || { echo "FATAL: the stream cases did not run" >&2; exit 1; }
for side in ref cand; do
  mkfifo "$tmp/$side/nest/fifo"
  expect_compare "ordinary pipe in $side" 2 "not a regular file: nest/fifo"
  rm "$tmp/$side/nest/fifo"
  mkfifo "$tmp/$side/nest/prepare_run.log"
  expect_compare "pipe in $side" 2 "not a regular file: nest/prepare_run.log"
  rm "$tmp/$side/nest/prepare_run.log"
done
mkdir "$tmp/ref/nest/prepare_run.log"
touch "$tmp/ref/nest/prepare_run.log/output"
expect_compare "excluded name applies only to files" 1 "nest/prepare_run.log/output  file missing from the candidate run"
rm -r "$tmp/ref/nest/prepare_run.log"
chmod 000 "$tmp/ref/nest"
expect_compare "directory unreadable" 2 "Permission denied
nest"
chmod 700 "$tmp/ref/nest"
chmod 000 "$tmp/cand/"*.data
expect_compare "file unreadable" 2 "Permission denied
Eta.0000000010.001.001.data"
chmod 600 "$tmp/cand/"*.data
dd if=/dev/zero of="$tmp/ref/large" bs=1048576 count=1 2>/dev/null
cp "$tmp/ref/large" "$tmp/cand/large"
echo a >> "$tmp/ref/large"
echo b >> "$tmp/cand/large"
expect_compare "difference beyond the first chunk" 1 "large  file differs byte-for-byte"
rm "$tmp/ref/large" "$tmp/cand/large"

rm "$tmp/cand/output.txt"
expect_compare "missing candidate output" 1 "output.txt  file missing from the candidate run"
ln -s "$tmp/ref/output.txt" "$tmp/cand/output.txt"
expect_compare "symlinked candidate output" 1 "output.txt  file missing from the candidate run"
rm "$tmp/cand/output.txt"
mv "$tmp/ref/output.txt" "$tmp/cand/output.txt"
expect_compare "missing reference output" 2 "reference run has no output.txt"
expect_exact "compare: mth needs output.txt" 2 "reference run has no output.txt" $compare mth "$tmp/ref" "$tmp/cand"
ln -s "$tmp/cand/output.txt" "$tmp/ref/output.txt"
expect_compare "symlinked reference output" 2 "reference run has no output.txt"
rm "$tmp/ref/output.txt"
grep -v '%MON' "$tmp/cand/output.txt" > "$tmp/ref/output.txt"
expect_compare "reference without monitor lines" 2 "nothing would be compared"
cp "$tmp/cand/output.txt" "$tmp/ref/STDOUT.0000"
expect_exact "compare: mth ignores rank zero as a monitor source" 2 'reference output.txt has no "%MON"' \
  $compare mth "$tmp/ref" "$tmp/cand"
rm "$tmp/ref/STDOUT.0000"
cp "$tmp/cand/output.txt" "$tmp/ref/output.txt"
rm "$tmp/"{ref,cand}/*.{data,meta}
touch "$tmp/"{ref,cand}/{.gitignore,diagnostic}
ln -s diagnostic "$tmp/ref/link.nc"
expect_compare "no reference state" 2 "no .data/.meta/.nc state files"
# The NetCDF-only and asymmetric state cases need valid files on disk.
nc_version=$(uv run --no-project --quiet python scripts/guards/constraint.py stack.tools.netcdf4) || exit 1
expect_accept "compare: NetCDF content, required attributes and read failures" \
  uv run --no-project --isolated --quiet --with "netCDF4==$nc_version" -- python scripts/selftest/netcdf.py "$nc_version"
for file in nest/only.data nest/only.meta; do
  echo a > "$tmp/ref/$file"
  echo a > "$tmp/cand/$file"
  expect_compare "$file alone" 0 "=compare: 2 monitor lines and 3 files identical."
  echo b > "$tmp/cand/$file"
  expect_compare "$file differs" 1 "$file  file differs byte-for-byte"
  rm "$tmp/ref/$file" "$tmp/cand/$file"
done
touch "$tmp/"{ref,cand}/state.data "$tmp/ref/d"{11..30}
expect_compare "at the report limit" 1 "20 differences): 3 files compared
d30  file missing from the candidate run"
expect_accept "compare: no omitted detail" test "${out#*... and }" = "$out"
touch "$tmp/ref/d31"
expect_compare "over the report limit" 1 "21 differences): 3 files compared
d11  file missing from the candidate run
d30  file missing from the candidate run
... and 1 more"
expect_accept "compare: twenty details" test "$(printf '%s\n' "$out" | grep -c '^  d[0-9]')" -eq 20

# ── 15. Oracle driver configuration ────────────────────────────
expect_reject "oracle driver without connection settings (fails loud)" "MITGCM_HPC_HOST is not set" \
  env -u MITGCM_HPC_HOST -u MITGCM_HPC_DIR bash scripts/oracle/hpc.sh compare

# With settings present, the driver must pass every local validation (pin,
# experiment, genmake2 flags as constraints.yaml holds them) and stop only at
# the host, which does not exist: `.invalid` never resolves.
expect_reject "oracle driver passes local validation, stops at the unreachable host" "cannot reach" \
  env MITGCM_HPC_HOST=unreachable.invalid MITGCM_HPC_DIR=/nowhere bash scripts/oracle/hpc.sh compare exp1

# ── 16. Oracle driver output holds no cluster name ─────────────
# A stub cluster, first on PATH: one script under the names of ssh and of the
# tools ssh would run remotely. ssh runs the remote command here, as the invented
# user, and always writes private names to stderr. Every name is invented.
#   STUB_DROP    ssh exits 255 for a remote command matching this pattern
#   STUB_NODES   what sinfo lists; empty: sinfo fails
#   STUB_SBATCH  exit status of sbatch; STUB_REJECT=1: without a job number
#   STUB_VERDICT the status the job records
#   STUB_WATCH   file that must show the job number while the job still runs;
#                if it does not within 5 seconds, the job records ERROR
stub="$tmp/stub"
mkdir -p "$stub" "$tmp/lustre" && ln -s "$tmp/lustre" "$tmp/scratch" # so the physical path differs
cat > "$stub/ssh" <<'STUB'
#!/usr/bin/env bash
case "${0##*/}" in
  ssh)
    if [ "$1" = -G ]; then
      printf 'user zoltan-gw\nhostname gate.quartz.example\nport 22\n'
      exit 0
    fi
    while [ "$1" = -o ]; do shift 2; done
    echo "ssh: zoltan@gate.quartz.example (203.0.113.7): $*" >&2
    shift
    # shellcheck disable=SC2254  # intended: STUB_DROP is a pattern
    case "$*" in ${STUB_DROP:-none}) exit 255 ;; esac
    if [[ $* = *prepare-netcdf* && -n ${STUB_PREFLIGHT:-} ]]; then
      echo "login7 quartz"
      if [ "$STUB_PREFLIGHT" = 2 ]; then echo "netcdf-0-0-0 published"; else echo "netcdf-0-0-0 ready"; fi
      exit "$STUB_PREFLIGHT"
    fi
    cd / && USER=zoltan exec bash -c "$*"
    ;;
  hostname)
    case "${1:-}" in
      -f) echo login7.quartz.example ;;
      -s) echo login7 ;;
      *) echo login7.internal ;;
    esac
    ;;
  id) echo zoltan ;;
  sinfo) [ -n "${STUB_NODES-qn07 qn070 r-user qn07}" ] && printf '%s\n' ${STUB_NODES-qn07 qn070 r-user qn07} ;;
  sbatch)
    echo "Account proj-9 of zoltan: 1200 core-hours left on quartz"
    echo "sbatch: zoltan@login7 submits to quartz" >&2
    [ -n "${STUB_REJECT:-}" ] || echo "Submitted batch job 4711 on cluster quartz"
    if [ -n "${STUB_WATCH:-}" ]; then
      tries=0
      until grep -q "batch job 4711" "$STUB_WATCH"; do
        tries=$((tries + 1))
        if [ "$tries" -gt 25 ]; then
          STUB_VERDICT=ERROR
          break
        fi
        sleep 0.2
      done
    fi
    selection=""
    while [[ $1 = --* ]]; do
      case "$1" in --nodelist=*) selection="$selection$1" ;; esac
      case "$1" in --output=*) log="${1#--output=}" ;; esac
      shift
    done
    if [[ $log = */references/* ]] && { [ -z "${STUB_TOOLS:-}" ] || [ "${STUB_ACTION:-}" = failed ]; }; then
      prep="${log#*/references/}"
      printf 'ready\n%s\n' "${prep%/slurm.log}" > "${log%/*}/preparation"
      [ "${STUB_ACTION:-}" != failed ]
      exit $?
    fi
    if [ -n "${STUB_TOOLS:-}" ]; then
      echo submitted >> "$STUB_TOOLS/submissions"
      [ "$selection" = "${STUB_NODE:+--nodelist=$STUB_NODE}" ] || exit 2
      case "${STUB_ACTION:-}" in
        libnetcdff-dev | libnetcdff7)
          for archive in "$2"/netcdf-fortran/*/"${STUB_ACTION}_"*.deb; do
            echo damaged > "$archive" || exit 2
          done ;;
        lost-module) rm "$2"/netcdf-fortran/*/prefix/include/netcdf.mod || exit 2 ;;
        skip) exit 0 ;;
        malformed) echo nonsense > "${log%/*}/preparation"; exit 0 ;;
        mismatch) printf 'ready\nwrong/item\n' > "${log%/*}/preparation"; exit 0 ;;
        drop) exit 255 ;;
      esac
      PATH="$STUB_TOOLS:$PATH" exec /bin/bash "$@" > "$log" 2>&1
    fi
    dir="${log%/jobs/*}"
    {
      echo "from hidden-alias, gate.quartz.example, login7.quartz.example and login7"
      echo "on qn070, qn07 and r-user as zoltan (zoltan-gw)"
      echo "full names qn07.quartz.example, r-user.quartz.example and login7.internal"
      echo "in $dir/src and $(cd "$dir" && pwd -P)/state"
      printf 'not UTF-8: \377\n'
    } > "$log"
    printf '%s\n%s\n' "${STUB_VERDICT:-PASS}" "ran in $dir on qn070" > "${log%/*}/verdict"
    exit "${STUB_SBATCH:-0}"
    ;;
esac
STUB
chmod +x "$stub/ssh"
for tool in hostname id sinfo sbatch; do ln -s ssh "$stub/$tool"; done
. "$repo_root/scripts/selftest/netcdf-fortran.sh" || exit 1
cat > .hpc.env <<ENV
MITGCM_HPC_HOST=hidden-alias
MITGCM_HPC_DIR='$tmp/scratch/\$USER/oracle/'
ENV

# on_stub [VAR=VALUE...] CMD... — run CMD against the stub cluster.
on_stub() {
  env -u GIT_SSH -u GIT_SSH_COMMAND PATH="$stub:$PATH" "$@" 2>&1
}

# leaks TEXT — TEXT holds a private name outside the placeholders.
leaks() {
  printf '%s\n' "$1" | LC_ALL=C sed 's/<cluster-[a-z]*>//g' | LC_ALL=C grep -aE \
    "hidden-alias|quartz|203\.0\.113|login7|zoltan|qn07|r-user|core-hours|proj-9|${tmp##*/}"
}

# expect_oracle NAME STATUS LINES [VAR=VALUE...] CMD... — CMD must exit with
# STATUS, print every one of LINES as a whole line, and leak nothing.
expect_oracle() {
  name="$1" want_rc="$2" lines="$3"
  shift 3
  out=$(on_stub "$@")
  rc=$?
  why=""
  [ "$rc" -eq "$want_rc" ] || why="exit $rc, expected $want_rc"
  while IFS= read -r line; do
    printf '%s\n' "$out" | LC_ALL=C grep -axF -- "$line" > /dev/null || why="$why; missing line \"$line\""
  done <<< "$lines"
  ! leaks "$out" > /dev/null || why="$why; private names in the output"
  if [ -z "$why" ]; then
    echo "PASS  $name (exit $rc)"
    pass=$((pass + 1))
  else
    echo "FAIL  $name — $why:"
    printf '%s\n' "$out" | sed 's/^/        /'
    fail=$((fail + 1))
  fi
}

hpc="scripts/oracle/hpc.sh"
job_log="from <cluster-host>, <cluster-host>, <cluster-host> and <cluster-host>
on <cluster-node>, <cluster-node> and <cluster-node> as <cluster-user> (<cluster-user>)
full names <cluster-node>, <cluster-node> and <cluster-host>
in <cluster-dir>/src and <cluster-dir>/state"
detail="ran in <cluster-dir> on <cluster-node>"

expect_oracle "oracle output: unreachable host, ssh error withheld" 2 \
  "oracle: cannot reach the cluster host over SSH (exit status 255)" STUB_DROP='*' bash $hpc compare exp1
expect_oracle "oracle output: node names not available" 2 \
  "oracle: cannot collect the cluster's names: no \"node\" (exit status 1)" STUB_NODES= bash $hpc compare exp1
expect_reject "oracle names: an incomplete set is not recorded" "No such file" ls .hpc.names
expect_oracle "oracle output: compare on first use, log redacted, banner dropped" 0 \
  "Submitted batch job 4711
$job_log
oracle: PASS — $detail" bash $hpc compare exp1
expect_accept "oracle driver: L9 verdict under experiment, input set, run mode and commit" \
  test -f "$tmp/scratch/zoltan/oracle/jobs/exp1/input/single/$(git rev-parse HEAD)/verdict"

{
  printf '%s\n' "alias hidden-alias" "dir $tmp/scratch/zoltan/oracle" "dir $(cd "$tmp/lustre" && pwd -P)/zoltan/oracle"
  printf '%s\n' "host gate.quartz.example" "host login7" "host login7.internal" "host login7.quartz.example"
  printf '%s\n' "node qn07" "node qn070" "node r-user" "user zoltan" "user zoltan-gw"
  printf '%s\n' "node qn07.quartz.example" "node qn070.quartz.example" "node r-user.quartz.example"
} | LC_ALL=C sort > "$tmp/names"
expect_accept "oracle names: all five kinds recorded" diff "$tmp/names" .hpc.names
expect_oracle "oracle output: result prints an old log redacted" 0 "$job_log
oracle: PASS — $detail" bash $hpc result exp1
expect_accept "oracle names: a second connection adds no line" diff "$tmp/names" .hpc.names
expect_oracle "oracle output: old log after the nodes were renamed" 0 "$job_log" STUB_NODES=zn1 bash $hpc result exp1
printf '%s\n' "node zn1" "node zn1.quartz.example" | LC_ALL=C sort - "$tmp/names" > "$tmp/names-union"
expect_accept "oracle names: old and new nodes are kept" diff "$tmp/names-union" .hpc.names
expect_accept "oracle names: ignored by git" git check-ignore .hpc.names
expect_accept "oracle names: temporary file ignored by git" git check-ignore .hpc.names.Ab12Cd
expect_oracle "oracle output: ref mode, nothing leaks under bash -x" 0 \
  "oracle: reference for exp1 input=input runmode=single at $(git rev-parse HEAD^) is ready" bash -x $hpc ref exp1

# The reverse of the cases above: a python3 that copies its input in place of the
# redactor (the only `python3 -c`) must make the same check find names. Only a raw
# line of the job log counts: a crash that prints a fixture path proves nothing.
mkdir "$tmp/unredacted"
printf '#!/bin/sh\n[ "$1" = -c ] && exec cat\nexec "%s" "$@"\n' "$(command -v python3)" > "$tmp/unredacted/python3"
chmod +x "$tmp/unredacted/python3"
expect_accept "oracle output: the leak check fires without the redaction" \
  leaks "$(on_stub PATH="$tmp/unredacted:$stub:$PATH" bash $hpc compare exp1 |
    LC_ALL=C grep -axF "on qn070, qn07 and r-user as zoltan (zoltan-gw)")"

expect_oracle "oracle output: FAIL keeps exit 1" 1 "Submitted batch job 4711
oracle: FAIL — $detail" STUB_VERDICT=FAIL STUB_SBATCH=1 bash $hpc compare exp1
expect_oracle "oracle output: ERROR keeps exit 2" 2 "Submitted batch job 4711
oracle: ERROR — $detail" STUB_VERDICT=ERROR STUB_SBATCH=2 bash $hpc compare exp1
expect_oracle "oracle output: connection lost after the job was accepted" 2 \
  "Submitted batch job 4711
oracle: the SSH connection dropped while waiting; the job keeps running — re-check with 'make compare-result EXP=exp1 INPUT=input RUNMODE=single REV=$(git rev-parse HEAD)'" \
  STUB_SBATCH=255 bash $hpc compare exp1
# tee shows the stub what has been printed so far.
expect_oracle "oracle output: job number printed while the job runs" 0 "Submitted batch job 4711
oracle: PASS — $detail" STUB_WATCH="$tmp/so-far" bash -o pipefail -c "bash $hpc compare exp1 | tee '$tmp/so-far'"
expect_oracle "oracle output: rejected submission" 2 "oracle: submission failed (exit status 1)" \
  STUB_REJECT=1 STUB_SBATCH=1 bash $hpc compare exp1
expect_oracle "oracle output: git push fails" 2 \
  "oracle: git push to the cluster repository failed (exit status 128)" STUB_DROP='*receive-pack*' bash $hpc compare exp1
expect_oracle "oracle output: connection lost before the verdict is read" 2 \
  "oracle: the SSH connection failed while reading the verdict; re-check with 'make compare-result EXP=exp1 INPUT=input RUNMODE=single REV=$(git rev-parse HEAD)'" \
  STUB_DROP='*/verdict*' bash $hpc result exp1
echo '[ -n "" ] && MITGCM_HPC_CPUS=1' >> .hpc.env
expect_oracle "oracle output: valid .hpc.env whose last command returns non-zero" 0 \
  "oracle: PASS — $detail" bash $hpc result exp1
printf '%s\n' "MITGCM_HPC_PARTITION=batch zoltan" "MITGCM_HPC_TIME=60" >> .hpc.env
expect_oracle "oracle output: broken line inside .hpc.env, not quoted" 2 \
  "oracle: .hpc.env does not load cleanly" bash $hpc result exp1
rm -f .hpc.env .hpc.names
cp "$tmp/constraints" constraints.yaml

# ── 17. Private cluster names ──────────────────────────────────
# Section 16's invented names and its leak check. Cases that assert the guard's
# own exit status run it directly: through make, every failure is exit 2.
guard="scripts/guards/check-private-names.sh"
title="private-names: cluster names in files on their way into this public fork:"
unknown="private-names: this working tree has .hpc.env but no .hpc.names, so the real names are unknown
  fix: connect to the cluster once from that working tree (for example \`make compare-result\`)"
incomplete="private-names: .hpc.names in this working tree is incomplete:"
known_names() {
  printf '%s\n' "alias hidden-alias" "dir /lustre/proj-9/oracle" "host login7.quartz.example" \
    "node c3f1" "node qn07" "user zoltan" > .hpc.names
}
# stage FILE LINE... — stage FILE holding LINEs; unstage drops all such files.
stage() {
  mkdir -p "$(dirname "$1")" && printf '%s\n' "${@:2}" > "$1" && git add -- "$1"
}
unstage() {
  git reset --quiet --hard
}

stage notes/run.txt "ran as zoltan"
expect_oracle "private names: neither file, 0 names" 0 \
  "private-names: 0 names to look for (no .hpc.env, no .hpc.names)." bash $guard
cat > .hpc.env <<'ENV'
MITGCM_HPC_HOST=hidden-alias
MITGCM_HPC_DIR='/lustre/$USER/oracle'
ENV
expect_oracle "private names: settings without recorded names" 2 "$unknown" bash $guard
known_names
echo 'dir /lustre/$USER/oracle' >> .hpc.names
expect_oracle "private names: unexpanded variable" 2 "$incomplete
  line 7: the value holds an unexpanded variable" bash $guard
printf '%s\n' "node qn07" "host login7.quartz.example" > .hpc.names
expect_oracle "private names: no user recorded" 2 "$incomplete
  no usable \"user\" line" bash $guard
known_names
printf '%s\n' "cluster quartz" "node" $'host login7\r' >> .hpc.names
expect_oracle "private names: malformed lines, not quoted" 2 "$incomplete
  line 7: not \"<kind> <value>\"
  line 8: not \"<kind> <value>\"
  line 9: not \"<kind> <value>\"" bash $guard
known_names
unstage

stage notes/run.txt "a clean line" "on login7.quartz.example"
expect_oracle "private names: host name staged" 1 "$title
  notes/run.txt:2" bash $guard
expect_oracle "private names: nothing leaks under bash -x" 1 "  notes/run.txt:2" bash -x $guard
expect_reject "private names, staged (make)" "$title" make -s private-names-staged
expect_reject "private names, staged (commit hook)" "$title" bash .git-hooks/pre-commit
unstage
stage notes/user.txt "ran as zoltan"
stage notes/dir.txt "in /lustre/proj-9/oracle/jobs"
expect_oracle "private names: real user and expanded path behind an alias and \$USER" 1 "$title
  notes/dir.txt:1
  notes/user.txt:1" bash $guard
unstage

stage notes/words.txt "commits 9ac3f1d2, c3f1d2 and 9ac3f1" "/lustre/proj-9/oracle2"
expect_oracle "private names: part of a longer word is no name" 0 \
  "private-names: 1 files checked for 6 names, none found." bash $guard
unstage
stage notes/ends.txt "(c3f1)" "log_c3f1_out" "-I/lustre/proj-9/oracle/include"
expect_oracle "private names: next to punctuation, a path after -I" 1 "$title
  notes/ends.txt:1
  notes/ends.txt:2
  notes/ends.txt:3" bash $guard
# leaks does not know this short name; $out is the output of the case above.
expect_accept "private names: the short node name is not in that output" test "${out#*c3f1}" = "$out"
unstage

stage notes/qn07/clean.txt "a clean line"
stage notes/日志.txt "on qn07"
expect_oracle "private names: in a path, and under a non-ASCII path" 1 "$title
  notes/<cluster-node>/clean.txt  the path itself holds a name
  notes/日志.txt:1" bash $guard
unstage

pinned="scripts/oracle/job.sh"
echo "# on qn07" >> $pinned
added_at=$(($(wc -l < $pinned)))
git add $pinned && git show HEAD:$pinned > $pinned
expect_oracle "private names: staged, then removed from the working tree only" 1 "$title
  $pinned:$added_at" bash $guard
unstage
ln -sf /lustre/proj-9/oracle/job.sh $pinned && git add $pinned
expect_oracle "private names: target of a link, staged" 1 "  $pinned:1" bash $guard
expect_oracle "private names: target of a link, since pin" 1 "  $pinned:1" bash $guard --since-pin
unstage

echo "# on qn07" >> $pinned
git commit --quiet -am "chore: name a node in a file the pin has"
mkdir notes && echo "ran as zoltan" > notes/untracked.txt
expect_oracle "private names: since pin, committed change and untracked file" 1 "$title
  $pinned:$added_at
  notes/untracked.txt:1" bash $guard --since-pin
expect_reject "private names, since pin (make)" "$title" make -s private-names
expect_reject "private names, since pin (make check)" "$title" make -s check
rm -rf notes && git reset --quiet --hard HEAD^

# Mostly unchanged, so git would report a rename instead of an added file.
moved="scripts/oracle/moved.sh"
git mv $pinned $moved && echo "# on qn07" >> $moved && git add $moved
expect_oracle "private names: renamed file, staged" 1 "$title
  $moved:$added_at" bash $guard
git commit --quiet -m "chore: rename a file the pin has and name a node in it"
expect_oracle "private names: renamed file, since pin" 1 "$title
  $moved:$added_at" bash $guard --since-pin
git reset --quiet --hard HEAD^

git worktree add --quiet --detach "$tmp/linked"
cd "$tmp/linked" || exit 1
stage notes/run.txt "on qn07"
expect_oracle "private names: linked worktree uses the main one's names" 1 "$title
  notes/run.txt:1" bash $guard
mv "$fx/.hpc.names" "$tmp/names-aside"
expect_oracle "private names: linked worktree, main one has settings only" 2 \
  "${unknown/this working tree/the main working tree}" bash $guard
mv "$tmp/names-aside" "$fx/.hpc.names"
cp "$fx/.hpc.env" .
expect_oracle "private names: linked worktree with its own settings only" 2 "$unknown" bash $guard
cd "$fx" || exit 1
git worktree remove --force "$tmp/linked"
expect_accept "private names, since pin (clean tree)" make -s private-names
rm -f .hpc.env
stage notes/run.txt "a clean line" "on qn07"
expect_oracle "private names: recorded names without settings" 1 "$title
  notes/run.txt:2" bash $guard
unstage
rm -f .hpc.names

# ── Oracle job on stub tools ───────────────────────────────────
. "$repo_root/scripts/selftest/oracle-job.sh" || { echo "FATAL: the oracle job cases did not run" >&2; exit 1; }
. "$repo_root/scripts/selftest/oracle-mth.sh" || { echo "FATAL: the OpenMP cases did not run" >&2; exit 1; }
. "$repo_root/scripts/selftest/oracle-mpi.sh" || { echo "FATAL: the MPI cases did not run" >&2; exit 1; }
. "$repo_root/scripts/selftest/oracle-coupled.sh" || exit 1
. "$repo_root/scripts/selftest/sweep-task.sh" || exit 1
. "$repo_root/scripts/selftest/oracle-case.sh" || { echo "FATAL: the oracle command cases did not run" >&2; exit 1; }

# ── Test pairing ───────────────────────────────────────────────
. "$repo_root/scripts/selftest/test-pairing.sh" || { echo "FATAL: the test pairing cases did not run" >&2; exit 1; }

# ── C++ unit tests ─────────────────────────────────────────────
. "$repo_root/scripts/selftest/unit-tests.sh" || { echo "FATAL: the unit test cases did not run" >&2; exit 1; }

# ── C++ line coverage ──────────────────────────────────────────
. "$repo_root/scripts/selftest/coverage.sh" || { echo "FATAL: the coverage cases did not run" >&2; exit 1; }

# ── 18. Every violation is gone again ──────────────────────────
expect_accept "all guards (clean tree after the violations were removed)" make -s check

echo
echo "guardrail self-test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
