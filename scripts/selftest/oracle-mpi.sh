# shellcheck shell=bash disable=SC2154  # sourced after oracle-job.sh
# The launcher must be invoked only for an MPI build. The model writes its
# monitor statistics on rank zero. The launcher's own monitor is a decoy.
export JOB_MPI_VERSION=4.1.0 JOB_LAUNCHES="$job_root/launches"
cat > "$job_tools/mpirun" <<'STUB'
#!/bin/sh
if [ "$1" = --version ]; then
  if [ "$JOB_MPI_VERSION" = broken ]; then echo "partial version"; exit 1; fi
  echo "$JOB_MPI_VERSION"
  exit 0
fi
[ "$1" = --oversubscribe ] && [ "$2" = -np ] && [ -f ../build/mpi-build ] || exit 12
echo "$3" >> "$JOB_LAUNCHES"
[ "$3" -le 12 ] || exit 14 # the largest fixture has twelve ranks, even on a broken size check
echo "%MON launcher"
echo "launcher diagnostic" >&2
JOB_INPUT=mpi "$4" > STDOUT.0000 2> STDERR.0000 || exit 13
if [ -f no_monitor ]; then echo "PROGRAM MAIN: Execution ended Normally" > STDOUT.0000; fi
rank=1
while [ "$rank" -lt "$3" ]; do
  suffix=$(printf '%04d' "$rank")
  echo "PROGRAM MAIN: Execution ended Normally" > "STDOUT.$suffix"
  : > "STDERR.$suffix"
  rank=$((rank + 1))
done
if [ -f no_monitor ]; then echo "%MON other" >> STDOUT.0001; fi
if [ -f no_zero ]; then rm STDOUT.0000; fi
if [ -f no_marker ]; then echo "interrupted" > STDOUT.0002; fi
if [ -f no_rank ]; then rm STDOUT.0005; fi
if [ -f warning ]; then echo "warning" >> STDERR.0004; fi
if [ -f late_mpi ]; then exit 19; fi
STUB
chmod +x "$job_tools/mpirun"

candidate_job bad-size code/SIZE.h_mpi '     & nPx = 2,' '     & nPy = 1+2,'
mpi_bad=$job_sha
candidate_job zero-size code/SIZE.h_mpi '     & nPx = 0,' '     & nPy = 1,'
mpi_zero=$job_sha
candidate_job duplicate-size code/SIZE.h_mpi '     & nPx = 1,' '     & nPy = 1,' '     & nPx = 1,'
mpi_duplicate=$job_sha
candidate_job huge-size code/SIZE.h_mpi '     & nPx = 65536,' '     & nPy = 65536,'
mpi_huge=$job_sha
candidate_job other-size code/SIZE.h_mpi '     & nPx = 4,' '     & nPy = 3,'
mpi_other=$job_sha
candidate_job no-monitor input/no_monitor yes
mpi_silent=$job_sha
candidate_job mpi-warning input/warning yes
mpi_warning=$job_sha

fresh_job mpi
: > "$JOB_LAUNCHES"
expect_job "single uses original headers and data" 0 PASS "runmode=single" "ref cand" "" run_job compare "$job_same"
expect_accept "single did not launch MPI" test ! -s "$JOB_LAUNCHES"
job_runmode=mpi
expect_job "MPI missing size" 2 ERROR "SIZE.h_mpi" "" "" submit_job "$job_dir" exp2 "$job_pin" "$job_same" fixture_a 2 compare ""
expect_job "MPI missing size during preparation" 2 unavailable "SIZE.h_mpi" "" "" \
  submit_job "$job_dir" exp2 "$job_pin" "$job_pin" fixture_a 2 ref ""
for mpi_invalid in "$mpi_bad" "$mpi_zero" "$mpi_duplicate" "$mpi_huge"; do
  expect_job "MPI invalid size" 2 ERROR "SIZE.h_mpi" "" "" submit_job "$job_dir" exp1 "$mpi_invalid" "$job_same" fixture_a 2 compare ""
done
expect_job "MPI invalid candidate size" 2 ERROR "SIZE.h_mpi" "" "" run_job compare "$mpi_bad"
expect_accept "bad sizes never launched" test ! -s "$JOB_LAUNCHES"
expect_job "MPI headers and input overrides, monitor on rank zero only" 0 PASS "runmode=mpi" "ref cand" \
  "compare: 1 monitor lines and 16 files identical." run_job compare "$job_same"
expect_accept "MPI nPx by nPy for both sides" test "$(paste -sd ' ' "$JOB_LAUNCHES")" = "6 6"
expect_accept "MPI separate fingerprints" kept_job 2 exp1/input/mpi exp1/input/single
mpi_cache=$(echo "$job_dir/cache/$job_pin"/*/exp1/input/mpi)
expect_accept "MPI mode in fingerprint" grep -Fxq 'run mode: mpi' "$mpi_cache/../../../fingerprint"
expect_accept "MPI version in fingerprint" grep -Fxq 'MPI version: 4.1.0' "$mpi_cache/../../../fingerprint"
expect_accept "MPI launcher stdout" grep -Fxq '%MON launcher' "$mpi_cache/output.txt"
expect_accept "MPI launcher stderr" grep -Fxq 'launcher diagnostic' "$mpi_cache/stderr.txt"
expect_job "MPI cache hit" 0 PASS "files=16" cand "$job_cached" run_job compare "$job_same"
expect_job "MPI changed candidate layout" 1 FAIL "differs from pin" cand "STDOUT.0011  file missing" run_job compare "$mpi_other"
expect_accept "MPI reads candidate layout" test "$(tail -1 "$JOB_LAUNCHES")" = 12
expect_job "MPI nonzero rank diagnostic" 1 FAIL "differs from pin" cand "STDERR.0004  line 1 differs" run_job compare "$mpi_warning"
expect_job "MPI other monitors cannot replace rank zero" 2 ERROR "could not compare" "ref cand" \
  'reference STDOUT.0000 has no "%MON"' submit_job "$job_dir" exp1 "$mpi_silent" "$job_same" fixture_a 2 compare ""
JOB_MPI_VERSION=4.1.1
expect_job "MPI version changed" 0 ready "exp1/input/mpi/$job_pin" ref "$job_built" run_job ref "$job_pin"
for JOB_MPI_VERSION in broken "" " "; do
  expect_job "MPI version unavailable" 2 ERROR "MPI version" "" "" run_job compare "$job_same"
done
JOB_MPI_VERSION=4.1.0
expect_job "MPI original version cached" 0 PASS "files=16" cand "$job_cached" run_job compare "$job_same"

# One bad run as candidate, then the very same commit as reference.
failed_run_job() {
  candidate_job "$1" "input/$1" yes
  fresh_job "$1"
  expect_job "$1 candidate" 1 FAIL "candidate build or run failed" "ref cand" "$2" run_job compare "$job_sha"
  expect_job "$1 reference" 2 ERROR "reference build or run failed" ref "$2" \
    submit_job "$job_dir" exp1 "$job_sha" "$job_same" fixture_a 2 compare ""
}
failed_run_job no_zero STDOUT.0000
failed_run_job no_marker STDOUT.0002
failed_run_job no_rank STDOUT.0005
failed_run_job late_mpi "exit 19"
job_runmode=single
failed_run_job missing_end "no normal end in output.txt"
failed_run_job late_exit "exit 17"
