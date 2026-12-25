# shellcheck shell=bash disable=SC2154  # sourced after oracle-job.sh
# The launcher must be invoked only for an MPI build. The model writes its
# monitor statistics on rank zero. The launcher's own monitor is a decoy.
export JOB_MPI_VERSION=4.1.0 JOB_LAUNCHES="$job_root/launches"
mpi_version=$JOB_MPI_VERSION
mpi_pkg="$job_root/openmpi"
mkdir "$mpi_pkg"
cat > "$mpi_pkg/mpirun" <<'STUB'
#!/bin/sh
if [ -n "${JOB_OVERRIDES:-}" ]; then
  [ "$SLURM_JOB_NAME" = fixture ] || exit 1
  [ -z "${OPAL_LIBDIR:-}${OPAL_PKGDATADIR:-}${OPAL_DESTDIR:-}" ] || exit 1
fi
if [ "$1" = --version ]; then
  if [ "$JOB_MPI_VERSION" = broken ]; then echo "partial version"; exit 1; fi
  echo "mpirun (Open MPI) $JOB_MPI_VERSION"
  exit 0
fi
if [ -f ./launch-coupled ]; then exec /bin/bash ./launch-coupled "$@"; fi
[ "$1" = --oversubscribe ] && [ "$2" = -np ] && [ -f ../build/mpi-build ] || exit 12
echo "$3" >> "$JOB_LAUNCHES"
[ "$3" -le 12 ] || exit 14 # the largest fixture has twelve ranks, even on a broken size check
echo "%MON launcher"
echo "launcher diagnostic" >&2
ranks=$3
shift 3
i=0
while [ "$i" -lt "$ranks" ]; do
  rank=$i
  if [ -f reverse ]; then rank=$((ranks - 1 - i)); fi
  export JOB_INPUT=mpi JOB_RANK=$rank OMPI_COMM_WORLD_RANK=$rank
  if [ "$rank" = 1 ]; then
    if [ -f unset_rank ]; then unset OMPI_COMM_WORLD_RANK; fi
    if [ -f bad_rank ]; then OMPI_COMM_WORLD_RANK=invalid; fi
    if [ -f padded_rank ]; then OMPI_COMM_WORLD_RANK=01; fi
    if [ -f out_of_range ]; then OMPI_COMM_WORLD_RANK=$ranks; fi
    if [ -f duplicate_rank ]; then OMPI_COMM_WORLD_RANK=0; fi
  fi
  "$@" || exit 13
  i=$((i + 1))
done
if [ -f lost_capture ]; then rm -f mpi-streams/1/stderr.txt; fi
if [ -f lost_stdout ]; then rm -f mpi-streams/5/output.txt; fi
if [ -f linked_file ]; then ln -sf output.txt mpi-streams/0/stderr.txt; fi
if [ -f linked_rank ]; then mv mpi-streams/1 moved && ln -s ../moved mpi-streams/1; fi
if [ -f linked_root ]; then mv mpi-streams moved && ln -s moved mpi-streams; fi
if [ -f no_monitor ]; then echo "PROGRAM MAIN: Execution ended Normally" > STDOUT.0000; fi
rank=1
while [ "$rank" -lt "$ranks" ]; do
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
chmod +x "$mpi_pkg/mpirun"
. "$repo_root/scripts/selftest/openmpi.sh" || exit 1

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

# Exercise both spellings read by opal_wrapper, plus installation overrides.
mpi_external_job() {
  local key
  local -x JOB_OVERRIDES=1 SLURM_JOB_NAME=fixture
  for key in OMPI_{,MPI}{CC,CXX,FC,F77,CFLAGS,CXXFLAGS,FCFLAGS,FFLAGS,CPPFLAGS,LDFLAGS,LIBS} \
    OPAL_{PREFIX,EXEC_PREFIX,DESTDIR,BINDIR,SBINDIR,LIBEXECDIR,DATAROOTDIR,DATADIR,SYSCONFDIR,SHAREDSTATEDIR} \
    OPAL_{LOCALSTATEDIR,LIBDIR,INCLUDEDIR,INFODIR,MANDIR,PKGDATADIR,PKGLIBDIR,PKGINCLUDEDIR}; do
    local -x "$key=override"
  done
  run_job compare "$job_same"
}
fresh_job overrides
expect_job "single retains its environment" 0 PASS "runmode=single" "ref cand" "" mpi_external_job
job_runmode=mpi
expect_job "MPI isolates both builds" 0 PASS "files=28" "ref cand" "$job_built" mpi_external_job
expect_job "clean MPI reuses that reference" 0 PASS "files=28" cand "$job_cached" run_job compare "$job_same"
expect_job "MPI isolates a cached comparison" 0 PASS "files=28" cand "$job_cached" mpi_external_job
job_runmode=single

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
  "compare: 1 monitor lines and 28 files identical." run_job compare "$job_same"
expect_accept "MPI nPx by nPy for both sides" test "$(paste -sd ' ' "$JOB_LAUNCHES")" = "6 6"
expect_accept "MPI separate fingerprints" kept_job 2 exp1/input/mpi exp1/input/single
mpi_cache=$(echo "$job_dir/cache/$job_pin"/*/exp1/input/mpi)
expect_accept "MPI mode in fingerprint" grep -Fxq 'run mode: mpi' "$mpi_cache/../../../fingerprint"
expect_accept "MPI version in fingerprint" grep -Fxq 'MPI version: 4.1.0' "$mpi_cache/../../../fingerprint"
expect_accept "MPI launcher stdout" grep -Fxq '%MON launcher' "$mpi_cache/output.txt"
expect_accept "MPI launcher stderr" grep -Fxq 'launcher diagnostic' "$mpi_cache/stderr.txt"
expect_accept "MPI separate streams in fingerprint" grep -Fxq 'MPI streams: per rank' "$mpi_cache/../../../fingerprint"
expect_accept "MPI isolated wrappers in fingerprint" grep -Fxq 'MPI wrappers: project settings' "$mpi_cache/../../../fingerprint"
expect_accept "MPI worker stdout" grep -Fxq 'worker 1' "$mpi_cache/mpi-streams/1/output.txt"
expect_accept "MPI worker stderr" test "$(cat "$mpi_cache/mpi-streams/1/stderr.txt")" = $'warning A\nwarning B'
expect_job "MPI cache hit" 0 PASS "files=28" cand "$job_cached" run_job compare "$job_same"
expect_job "MPI disabled package in candidate" 1 FAIL "genmake2 disabled packages: mnc" "" \
  "genmake2 disabled packages: mnc" run_job compare "$job_disabled"
expect_job "MPI disabled package in reference" 2 ERROR "genmake2 disabled packages: mnc" "" \
  "genmake2 disabled packages: mnc" submit_job "$job_dir" exp1 "$job_disabled" "$job_same" fixture_a 2 compare ""
expect_job "MPI changed candidate layout" 1 FAIL "differs from pin" cand "STDOUT.0011  file missing" run_job compare "$mpi_other"
expect_accept "MPI reads candidate layout" test "$(tail -1 "$JOB_LAUNCHES")" = 12
expect_job "MPI nonzero rank diagnostic" 1 FAIL "differs from pin" cand "STDERR.0004  line 1 differs" run_job compare "$mpi_warning"
expect_job "MPI other monitors cannot replace rank zero" 2 ERROR "could not compare" "ref cand" \
  'reference STDOUT.0000 has no "%MON"' submit_job "$job_dir" exp1 "$mpi_silent" "$job_same" fixture_a 2 compare ""
# The digest and the build environment distinguish both installs and references.
mpi_saved=$mpi_digest
cp "$mpi_tar" "$mpi_tar.saved"
mpi_builds="$job_dir/openmpi/builds"
expect_accept "same install used once" test "$(cat "$mpi_builds")" = building
expect_accept "MPI used allocated cores" grep -Fxq -- -j2 "$job_dir"/openmpi/*/bin/jobs
mpi_lib=$(echo "$job_dir"/openmpi/*/lib/libmpi.so)
cp "$mpi_lib" "$tmp/intact-library" || exit 1
echo changed > "$mpi_lib"
expect_accept "MPI damaged bytes preserve size" test "$(wc -c < "$mpi_lib")" -eq "$(wc -c < "$tmp/intact-library")"
expect_job "MPI corrupt library" 2 ERROR "Open MPI" "" "" run_job compare "$job_same"
expect_job "MPI corrupt library during preparation" 2 unavailable "Open MPI" "" "" run_job ref "$job_pin"
mv "$tmp/intact-library" "$mpi_lib" || exit 1
expect_job "MPI restored library" 0 PASS "files=28" cand "$job_cached" run_job compare "$job_same"
JOB_COMPILER=14.2
expect_job "MPI different compiler" 0 PASS "files=28" "ref cand" "project Open MPI $mpi_version built" run_job compare "$job_same"
JOB_COMPILER=13.3.0
touch "$mpi_pkg/change"
mpi_pack
expect_job "MPI different source" 0 PASS "files=28" "ref cand" "project Open MPI $mpi_version built" run_job compare "$job_same"
expect_accept "MPI distinct installs" test "$(wc -l < "$mpi_builds")" -eq 3
mpi_digest=$mpi_saved
echo corrupt > "$mpi_tar"
expect_job "MPI bad transfer" 2 ERROR "Open MPI" "" "" run_job compare "$job_same"
for mpi_error in reject missing compile_error install_error; do
  case "$mpi_error" in
    reject) mpi_reason="./configure failed (exit 1)" ;;
    compile_error) mpi_reason="make failed (exit 3)" ;;
    install_error) mpi_reason="make install failed (exit 4)" ;;
    missing) mpi_reason="Open MPI" ;;
  esac
  touch "$mpi_pkg/$mpi_error"
  mpi_pack
  expect_job "MPI $mpi_error compare" 2 ERROR "$mpi_reason" "" "" run_job compare "$job_same"
  expect_job "MPI $mpi_error ref" 2 unavailable "$mpi_reason" "" "" run_job ref "$job_pin"
  rm "$mpi_pkg/$mpi_error"
done
mv "$mpi_tar.saved" "$mpi_tar"
mpi_digest=$mpi_saved
expect_job "MPI original install reused" 0 PASS "files=28" cand "project Open MPI $mpi_version reused" run_job compare "$job_same"
for mpi_wrapper in "$job_dir"/openmpi/*/bin/mpicc; do rm "$mpi_wrapper"; done
expect_job "MPI damaged cache" 2 ERROR "Open MPI" "" "" run_job compare "$job_same"
fresh_job mpi-race
run_job compare "$job_same" > "$job_root/race.log" 2>&1 &
mpi_pid=$!
expect_accept "MPI parallel preparation" run_job ref "$job_pin"
wait "$mpi_pid"
expect_accept "MPI parallel comparison" test "$?" -eq 0
expect_accept "MPI concurrent install once" test "$(cat "$job_dir/openmpi/builds")" = building

JOB_MPI_VERSION=4.1.1 mpi_version=4.1.1
expect_job "MPI version changed" 0 ready "exp1/input/mpi/$job_pin" ref "$job_built" run_job ref "$job_pin"
for JOB_MPI_VERSION in broken "" " "; do
  expect_job "MPI version unavailable" 2 ERROR "MPI version" "" "" run_job compare "$job_same"
done
JOB_MPI_VERSION=4.1.0 mpi_version=4.1.0
expect_job "MPI original version cached" 0 PASS "files=28" cand "$job_cached" run_job compare "$job_same"

# Only the interleaving may change. In particular, reassigned preserves the
# merged byte stream while moving one warning to a different rank.
candidate_job reverse input/reverse yes
fresh_job reverse
expect_job "MPI reversed worker completion" 0 PASS "files=28" "ref cand" "files identical." run_job compare "$job_sha"
for mpi_change in altered reordered dropped duplicated reassigned altered_stdout; do
  candidate_job "$mpi_change" "input/$mpi_change" yes
  fresh_job "$mpi_change"
  mpi_stream=stderr
  [ "$mpi_change" != altered_stdout ] || mpi_stream=output
  expect_job "MPI $mpi_change" 1 FAIL "differs from pin" "ref cand" "/$mpi_stream.txt  line" run_job compare "$job_sha"
done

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
for mpi_invalid in unset_rank bad_rank padded_rank out_of_range duplicate_rank; do
  failed_run_job "$mpi_invalid" "exit 13"
done
failed_run_job lost_capture "mpi-streams/1/stderr.txt"
failed_run_job lost_stdout "mpi-streams/5/output.txt"
for mpi_invalid in linked_file linked_rank linked_root; do
  failed_run_job "$mpi_invalid" "invalid MPI capture"
done
candidate_job collision input/prepare_run '#!/bin/sh' 'mkdir occupied && ln -s occupied mpi-streams'
fresh_job collision
expect_job "MPI refuses an existing capture symlink" 1 FAIL "candidate build or run failed" "ref cand" \
  "cannot create mpi-streams" run_job compare "$job_sha"
job_runmode=single
failed_run_job missing_end "no normal end in output.txt"
failed_run_job late_exit "exit 17"
