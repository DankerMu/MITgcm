# shellcheck shell=bash disable=SC2154  # tmp and fx come from the sourcing script
# scripts/selftest/oracle-job.sh — cases for scripts/oracle/job.sh, which runs
# here unmodified against a small source repository and stub tools.
#
# Sourced by scripts/test-guardrails.sh, not run by hand: uses its $tmp, $fx,
# counters and expect_accept, and leaves the working directory at $fx.
# Functions and fixture variables defined here start with job_ or end in _job;
# expect_job reuses the scratch variables of the main script's expect_ helpers.

job_root="$tmp/job"
job_tools="$job_root/tools"
job_source="$job_root/source"
mkdir -p "$job_tools" "$job_source"

# ── Stub tools ─────────────────────────────────────────────────
# One script under four names, first on PATH only while job.sh runs.
#   JOB_COMPILER  version that gfortran reports
#   JOB_CPU       model name that lscpu reports
#   JOB_BUILDS    file that gets one line per build: ref or cand
#   JOB_OPTIONS   file that gets one line per genmake2 call: its options
#   JOB_MEET      directory where a build waits until two of its role are there;
#                 "released" in it gets the role of each build whose checkout
#                 still existed after the wait. Empty: no waiting.
#   JOB_TRIES     bound of each wait, in steps of 0.2 s: a job that never comes
#                 must fail the case, not hang the self-test
#   JOB_MODEL     the fake model; every build links to this one file, because
#                 macOS takes 0.4 s to check each new executable on its first run
export JOB_COMPILER=13.3.0 JOB_CPU="Fixture CPU 1" JOB_BUILDS="$job_root/builds" JOB_MODEL="$job_root/mitgcmuv"
export JOB_OPTIONS="$job_root/options" JOB_MEET="" JOB_TRIES=50
cat > "$job_tools/make" <<'STUB'
#!/bin/sh
if [ -f mpi-fixture ]; then exec ./mpi-fixture "$@"; fi
case "${0##*/} ${1:-}" in
  "gfortran --version") printf 'GNU Fortran (fixture) %s\nsecond line\n' "$JOB_COMPILER" ;;
  "lscpu ") printf 'Architecture:   fixture\nModel name:     %s\n' "$JOB_CPU" ;;
  "sha1sum ") cksum ;;
  "make depend")
    [ ! -f ../code/genmake-case ] || touch "$JOB_BUILDS.unchecked"
    [ -f Makefile ] && touch .depend ;;
  "make -j"*)
    case "$PWD" in
      */src/job.*/ref/*) role=ref ;;
      */src/job.*/cand/*) role=cand ;;
    esac
    echo "$role" >> "$JOB_BUILDS"
    # genmake2 writes into the root of the tree, so that is what must not be shared.
    root="${PWD%/verification/*}"
    mkdir "$root/occupied" || { echo "stub make: another build is using this checkout"; exit 2; }
    trap 'rmdir "$root/occupied"' EXIT
    if [ -n "$JOB_MEET" ]; then
      touch "$JOB_MEET/$role.$$"
      tries=0
      while set -- "$JOB_MEET/$role".*; [ "$#" -lt 2 ]; do
        tries=$((tries + 1))
        [ "$tries" -le "$JOB_TRIES" ] || { echo "stub make: no second $role build arrived"; exit 2; }
        sleep 0.2
      done
      [ ! -d "$root/verification" ] || echo "$role" >> "$JOB_MEET/released"
    fi
    [ -f .depend ] || exit 2
    if [ -f ../code/broken.F ]; then
      echo "stub make: broken.F does not compile"
      exit 2
    fi
    echo '#undef ALLOW_MNC' > PACKAGES_CONFIG.h
    if [ -n "${JOB_MNC_TEST:-}" ]; then
      "$JOB_MNC_TEST" "$PWD" || exit 2
    elif [ -n "${JOB_LSR_UNITS:-}" ]; then
      # Supply one preprocessed unit at a time for the job's post-build checks.
      cp "$JOB_LSR_UNITS"/* . || exit 2
      if [ -n "${MAKEFILES:-}" ] && grep -q 'seaice_lsr\.' "$MAKEFILES"; then echo "$role" >> "$JOB_BUILDS.rules"; fi
    elif [ -f ../code/lsr.mk ]; then
      [ ! -f ../code/omit-rules ] || unset MAKEFILES
      for src in ../code/*.F; do ln -s "$src" . || exit 2; done
      # Drop the fake make and compiler for the standalone OpenMP print fixture.
      PATH=${PATH#*:} make -f ../code/lsr.mk "$@" || exit 2
    fi
    if [ -n "${JOB_REGION_TEST:-}" ]; then "$JOB_REGION_TEST" "$PWD" || exit 2; fi
    ln -s "$JOB_MODEL" mitgcmuv
    ;;
  *)
    echo "stub: unexpected call: ${0##*/} $*" >&2
    exit 2
    ;;
esac
STUB
# The fake model reads its inputs by name in the run directory, as the real one
# does, so it also depends on job.sh linking them there. The files crash,
# pipe_output and prepared.log switch on one behaviour each, and so do
# subdirectory and unreadable (which stops a copy only if this is not run as root).
cat > "$JOB_MODEL" <<'FAKE'
#!/bin/sh
if [ -n "${JOB_HYBRID_TRACE:-}" ]; then echo ran >> "$JOB_HYBRID_TRACE"; fi
if [ -f ./model-coupled ]; then exec /bin/bash ./model-coupled "$0"; fi
if [ -f ../code/inspect-inputs ]; then echo "${PWD##*/}" >> "$JOB_BUILDS.runs"; fi
if [ -f ../code/inspect-threads ]; then
  echo "${OMP_NUM_THREADS-unset} ${OMP_STACKSIZE-unset} $(readlink eedata) $(head -1 eedata)" >> "$JOB_BUILDS.threads"
fi
if [ -x ../build/messages ]; then
  # Keep the team size from eedata even when the calling shell limits OpenMP.
  # A barrier on the single-caller message must fail this test, never hang CI.
  env -u OMP_THREAD_LIMIT OMP_DYNAMIC=FALSE uv run --offline --no-project -- python -c \
    'import subprocess; subprocess.run(["../build/messages"], timeout=15, check=True)' || exit 23
fi
[ "$(cat data.exch2)" = "${JOB_EXCH2:-${JOB_INPUT:-single}}" ] || exit 20
if [ "${JOB_INPUT:-}" = mpi ]; then
  echo "worker $JOB_RANK"
  case "$JOB_RANK" in
    1)
      if [ -f altered_stdout ]; then echo extra; fi
      echo "warning A" >&2
      if [ ! -f dropped ] && [ ! -f reassigned ]; then echo "warning B" >&2; fi
      if [ -f duplicated ]; then echo "warning B" >&2; fi ;;
    2)
      if [ -f reassigned ]; then echo "warning B" >&2; fi
      if [ -f reordered ]; then echo "warning D" >&2; fi
      if [ -f altered ]; then echo "warning X" >&2; else echo "warning C" >&2; fi
      if [ ! -f reordered ]; then echo "warning D" >&2; fi ;;
  esac
  [ "$JOB_RANK" = 0 ] || exit 0
  if [ -x ../build/directory-test ]; then
    # MPI ranks are OpenMP workers in this standalone test. Bound broken barriers.
    env -u OMP_THREAD_LIMIT OMP_DYNAMIC=FALSE uv run --offline --no-project -- python -c \
      'import subprocess; subprocess.run(["../build/directory-test"], timeout=15, check=True)' || exit 23
  fi
  exec > STDOUT.0000 2> STDERR.0000
fi
if [ -x ../build/region-test ]; then ../build/region-test || exit 24; fi
echo "ran in ${PWD##*/}" # checkout paths differ between jobs
if [ -f ../code/inspect-inputs ]; then
  [ ! -L '*' ] || exit 21
  {
    echo "${PWD##*/}"
    for name in data data.pkg data.mnc data.exch2; do
      echo "$(readlink "$name")=$(cat "$name")"
    done
  } >> inputs.log
fi
echo "%MON eta_max = $(cat data)"
[ ! -f prepared.log ] || echo "%MON prepared = $(cat prepared.log)"
cat data > Eta.0000000010.data
echo " nDims = [   2 ];" > Eta.0000000010.meta
[ ! -f pipe_output ] || mkfifo pipe
[ ! -f subdirectory ] || { mkdir nested && echo output > nested/value; }
[ ! -f unreadable ] || { touch locked.log && chmod 000 locked.log; }
if [ -f crash ]; then
  echo "fixture crash" >&2
  exit 1
fi
if [ -f missing_end ]; then exit 0; fi
echo "PROGRAM MAIN: Execution ended Normally"
if [ -f late_exit ]; then exit 17; fi
FAKE
chmod +x "$job_tools/make" "$JOB_MODEL"
for tool in gfortran lscpu sha1sum; do ln -s make "$job_tools/$tool"; done

# ── Source repository ──────────────────────────────────────────
# The pin on one branch, and one branch per candidate, each one commit away.
job_git() {
  git -C "$job_source" "$@" || { echo "FATAL: git $1 failed in the job fixture" >&2; exit 1; }
}
job_exp="$job_source/verification/exp1"
mkdir -p "$job_exp/code" "$job_exp/input" "$job_exp/build" "$job_exp/run" "$job_source/tools/build_options"
echo "C     fixture" > "$job_exp/code/SIZE.h"
echo regular > "$job_exp/code/CPP_EEOPTIONS.h"
echo "1.25" > "$job_exp/input/data"
echo single > "$job_exp/input/data.exch2"
echo mpi > "$job_exp/input/data.exch2.mpi"
for dir in build run; do printf '*\n!.gitignore\n' > "$job_exp/$dir/.gitignore"; done
cp -R "$job_exp" "$job_source/verification/exp2"
printf 'C    & nPx = 1,\n     &   nPx = 2,\n     &   nPy = 3,\n' > "$job_exp/code/SIZE.h_mpi"
echo parallel > "$job_exp/code/CPP_EEOPTIONS.h_mpi"
echo extra > "$job_exp/code/EXTRA.h_mpi"
echo "FFLAGS=-O2" > "$job_source/tools/build_options/fixture_a"
echo "FFLAGS=-O3" > "$job_source/tools/build_options/fixture_b"
# Like the real one, the fake genmake2 rejects an argument that is not an option,
# also an empty one. It records the options it was called with.
cat > "$job_source/tools/genmake2" <<'FAKE'
#!/bin/sh
# genmake2 unlinks its own log. Only the calling shell sees package warnings.
[ "$(cat "$NETCDF_ROOT/include/netcdf.inc")" = include ] &&
  [ "$(cat "$NETCDF_ROOT/lib/libnetcdff.a")" = static ] &&
  [ "$(ls "$NETCDF_ROOT/lib")" = libnetcdff.a ] || exit 1
rm -f genmake.log
echo "generator's own log" > genmake.log
echo "WARNING: optional compiler feature unavailable"
[ -f "${2#-of=}" ] || exit 1
options="$*"
case " $options " in
  *" -mpi "*)
    [ "$MPI_INC_DIR" = "$MPI_HOME/include" ] && [ "${LD_LIBRARY_PATH%%:*}" = "$MPI_HOME/lib" ] || exit 1
    [ "$CC $FC $F90C" = "$MPI_HOME/bin/mpicc $MPI_HOME/bin/mpif77 $MPI_HOME/bin/mpif90" ] || exit 1
    [ "$(command -v mpirun)" = "$MPI_HOME/bin/mpirun" ] || exit 1
    if [ -n "${JOB_OVERRIDES:-}" ]; then
      [ "$SLURM_JOB_NAME" = fixture ] || exit 1
      if env | grep -Eq '^(OMPI_|OPAL_).*=[[:alnum:]]*override$'; then exit 1; fi
    fi
    mods=${1#-mods=}
    first=${mods%% *}
    [ "$1" = "-mods=$first ../code" ] || exit 1
    for header in SIZE.h CPP_EEOPTIONS.h EXTRA.h; do
      if [ "$header" = SIZE.h ] && [ -f ../code/atmosphere ] && [ ! -L "$first/$header" ]; then
        cmp "$first/$header" ../code/atmosphere || exit 1
        continue
      fi
      [ -L "$first/$header" ] && cmp "$first/$header" "../code/${header}_mpi" || exit 1
    done
    touch mpi-build ;;
  *) [ "$1" = -mods=../code ] && [ "$(cat ../code/CPP_EEOPTIONS.h)" = regular ] || exit 1
    [ -z "${JOB_OVERRIDES:-}" ] || [ "$OMPI_MPIFC" = override ] || exit 1 ;;
esac
shift 2
for option in "$@"; do
  case "$option" in
    -*) ;;
    *) echo "Error: unrecognized argument: $option"; exit 1 ;;
  esac
done
echo "options: $options" | tee -a "$JOB_OPTIONS" > Makefile
if [ -f ../code/genmake-case ]; then
  case "$(cat ../code/genmake-case)" in
    missing) rm -f genmake.out; exit 0 ;;
    empty) : > genmake.out; exit 0 ;;
    unreadable) chmod 000 genmake.out; exit 0 ;;
    stderr) exec >&2; set -- profiles ;;
    multi) set -- mnc profiles obsfit ;;
    *) set -- mnc ;;
  esac
  for package in "$@"; do
    echo "WARNING: the \"$package\" package was enabled but tests failed to compile"
    echo "  Due to this failure, the \"$package\" package is now DISABLED."
  done
  # A diagnostic in the tail alone would not identify which package was lost.
  for line in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do echo "checking $line"; done
  if grep -qx failed ../code/genmake-case; then exit 1; fi
fi
FAKE
chmod +x "$job_source/tools/genmake2"
job_git init --quiet .
job_git config user.name "guardrail self-test"
job_git config user.email "self-test@example.invalid"
job_git config commit.gpgsign false
# commit_job BRANCH — commit the tree on a new branch; its hash goes to $job_sha.
commit_job() {
  job_git checkout --quiet -b "$1"
  job_git add --all --force # --force: a user's global ignore file may name build/
  job_git commit --quiet -m "fixture: $1"
  job_sha=$(job_git rev-parse HEAD) || exit 1
}
commit_job pin
job_pin=$job_sha
# candidate_job BRANCH FILE LINE... — the selected base (default pin)
# with FILE, under exp1/, holding LINEs.
job_base=pin
candidate_job() {
  job_git checkout --quiet "$job_base"
  printf '%s\n' "${@:3}" > "$job_exp/$2"
  [ "${2##*/}" != prepare_run ] || chmod +x "$job_exp/$2"
  commit_job "$1"
}
candidate_job same code/NOTES "no effect on the output"
job_same=$job_sha
candidate_job disabled code/genmake-case stdout
job_disabled=$job_sha
candidate_job different input/data "1.26"
job_different=$job_sha
candidate_job broken code/broken.F "      BROKEN"
job_broken=$job_sha
candidate_job crash input/crash "yes"
job_crash=$job_sha
candidate_job pipe input/pipe_output "yes"
job_pipe=$job_sha
candidate_job prepare input/prepare_run '#!/bin/sh' 'echo 7 > prepared.log'
job_prepare=$job_sha
candidate_job subdirectory input/subdirectory "yes"
job_subdirectory=$job_sha
candidate_job unreadable input/unreadable "yes"
job_unreadable=$job_sha
job_git checkout --quiet pin
job_git rm -r --quiet verification/exp1/input
commit_job no-input
job_no_input=$job_sha

# ── Helpers ────────────────────────────────────────────────────
# fresh_job NAME — only the repository and the packages staged in section 16.
# $job_meet is the meeting place of its concurrent jobs. $job_foreign lists what
# others left in src/ and as temporary cache entries, which a job must not touch.
fresh_job() {
  job_dir="$job_root/$1" job_meet="$job_root/$1.meet" job_foreign=""
  mkdir "$job_dir" "$job_meet"
  cp -R "$tmp/scratch/zoltan/oracle/netcdf-fortran" "$job_dir/" || exit 1
  git clone --quiet --bare "$job_source" "$job_dir/repo.git" || exit 1
}

job_comparator="$fx/scripts/oracle/compare-runs.py"
job_input=input
job_runmode=single
# prepare_job DIR EXP PIN CAND... — the first half of submit_job.
prepare_job() {
  job_out="$1/jobs/$2/$job_input/$job_runmode/$4"
  job_record=verdict
  if [ "${7-}" = ref ]; then
    job_out="$1/references/$2/$job_input/$job_runmode/$3"
    job_record=preparation
  fi
  mkdir -p "$job_out" && cp "$job_comparator" "$job_out/compare-runs.py" || return 125
  cp "$fx/scripts/oracle/build.sh" "$job_out/" || return 125
  echo 'cxx/build-hybrid.sh mitgcm_cxx_driver_ cxx/src cxx/fortran cpp|cc|cxx|hpp|hh|ipp|inl|F|F90|h' > "$job_out/hybrid.pin"
  cp "$fx/scripts/oracle/netcdf-fortran.py" "$job_out/" || return 125
  echo "4.6+fixture $nc_dev $nc_lib" > "$job_out/netcdf-fortran.pin"
  if [ "$job_runmode" = mpi ] || [ "$job_runmode" = coupled ]; then
    mkdir -p "$1/openmpi"
    cp "$fx/scripts/oracle/openmpi.py" "$job_out/"
    cp "$mpi_tar" "$job_out/source" && mv -f "$job_out/source" "$1/openmpi/$mpi_digest.tar.bz2" || return 125
    echo "$mpi_version $mpi_digest" > "$job_out/openmpi.pin"
  fi
  rm -f "$job_out/$job_record"
}

# submit_job DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS — prepare the job
# directory, $job_out, as hpc.sh does on the cluster, then run job.sh with these
# arguments. /bin/bash is what its first line names: 3.2 on macOS.
submit_job() {
  prepare_job "$@" || return 125
  (cd "$1" && env PATH="$job_tools:$PATH" /bin/bash "$fx/scripts/oracle/job.sh" "$@" "$job_input" "$job_runmode")
}

# start_job EXP CAND — a compare job in the background; the execs make $! the
# shell of job.sh itself. The main script's EXIT trap ends what is not waited for.
start_job() {
  prepare_job "$job_dir" "$1" "$job_pin" "$2" || exit 1
  (cd "$job_dir" && exec env PATH="$job_tools:$PATH" JOB_MEET="$job_meet" JOB_BUILDS="$job_meet/builds" \
    /bin/bash "$fx/scripts/oracle/job.sh" "$job_dir" "$1" "$job_pin" "$2" fixture_a 2 compare "" input single) \
    > "$job_meet/$1-$2.log" 2>&1 &
}

# ended_job EXP CAND STATUS — a background job after its wait, for expect_job. Its
# builds are in $job_meet/builds, so expect_job itself sees none.
ended_job() {
  job_out="$job_dir/jobs/$1/input/single/$2"
  cat "$job_meet/$1-$2.log"
  return "$3"
}

# kept_job COUNT ENTRY... — the cache of the pin has COUNT directories, each with
# a fingerprint, and in all of them together exactly these EXP/INPUT/RUNMODE.
kept_job() {
  found=$(cd "$job_dir/cache/$job_pin" && find . -mindepth 4 -maxdepth 4 | cut -d / -f 3- | sort)
  echo "entries: $found"
  [ "$(find "$job_dir/cache/$job_pin" -mindepth 1 -maxdepth 1 | wc -l)" -eq "$1" ] &&
    [ "$(find "$job_dir/cache/$job_pin"/*/fingerprint -size +0 | wc -l)" -eq "$1" ] &&
    [ "$found" = "$(printf '%s\n' "${@:2}")" ]
}

# run_job MODE CAND — submit_job with the settings of the current case.
job_optfile=fixture_a
job_flags=""
run_job() {
  submit_job "$job_dir" exp1 "$job_pin" "$2" "$job_optfile" 2 "$1" "$job_flags"
}

# stand_in_job TEXT — compare $job_same with TEXT in place of the comparator, for
# this submission only: the local value ends with the function.
stand_in_job() {
  local job_comparator="$job_root/stand-in.py"
  printf '%s' "$1" > "$job_comparator"
  run_job compare "$job_same"
}

# expect_job NAME STATUS VERDICT DETAIL BUILDS TEXTS CMD... — CMD must exit with
# exactly STATUS, record VERDICT as the first line of the verdict file and DETAIL
# within the second (VERDICT "none": no such file), build exactly BUILDS ("ref",
# "cand", "ref cand" or "") and print every line of TEXTS, each as a substring.
# A line of TEXTS that starts with "!" must not be printed. After every job, src/
# is empty and the cache holds no temporary entry, apart from $job_foreign.
expect_job() {
  name="job: $1" want_rc="$2" want_verdict="$3" want_detail="$4" want_builds="$5" texts="$6"
  shift 6
  : > "$JOB_BUILDS"
  "$@" > "$job_root/output" 2>&1
  rc=$?
  out=$(cat "$job_root/output")
  why=""
  [ "$rc" -eq "$want_rc" ] || why="exit $rc, expected $want_rc"
  if [ "$want_verdict" = none ]; then
    [ ! -e "$job_out/verdict" ] || why="$why; a verdict was recorded"
  else
    if [ "$job_record" = preparation ]; then
      [ ! -e "$job_out/verdict" ] || why="$why; preparation wrote a verdict"
      [[ $out != *PASS* && $out != *FAIL* && $out != *ERROR* ]] || why="$why; preparation printed a verdict"
    fi
    got=$(sed -n 1p "$job_out/$job_record" 2>&1)
    [ "$got" = "$want_verdict" ] || why="$why; verdict \"$got\", expected \"$want_verdict\""
    got=$(sed -n 2p "$job_out/$job_record" 2>&1)
    case "$got" in *"$want_detail"*) ;; *) why="$why; detail \"$got\" lacks \"$want_detail\"" ;; esac
  fi
  got=$(paste -sd ' ' "$JOB_BUILDS")
  [ "$got" = "$want_builds" ] || why="$why; built \"$got\", expected \"$want_builds\""
  got=$(cd "$job_dir" && find src cache -path 'src/*' -prune -print -o -name '.tmp.*' -print 2> /dev/null)
  [ "$got" = "$job_foreign" ] || why="$why; left behind \"$got\", expected \"$job_foreign\""
  while IFS= read -r text; do
    case "$text" in
      !*) case "$out" in *"${text#!}"*) why="$why; printed \"${text#!}\"" ;; esac ;;
      *) case "$out" in *"$text"*) ;; *) why="$why; missing \"$text\"" ;; esac ;;
    esac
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

# Compare and preparation can both reach an empty package directory at once.
netcdf_job() (
  local dir="$tmp/netcdf-race"
  set -- "$dir" exp1 "$job_pin" "$job_same" fixture_a 2 "$1" "" input single
  prepare_job "$@" && cd "$dir" &&
    on_stub USER=zoltan /bin/bash "$fx/scripts/oracle/job.sh" "$@" prepare-netcdf
)
git clone --quiet --bare "$job_source" "$tmp/netcdf-race/repo.git" || exit 1
netcdf_job compare > "$tmp/netcdf-compare.log" 2>&1 &
nc_pid=$!
expect_accept "NetCDF concurrent reference" netcdf_job ref
wait "$nc_pid"
expect_accept "NetCDF concurrent comparison" test "$?" -eq 0
expect_accept "NetCDF concurrent install once" test "$(cat "$tmp/netcdf-race/extractions")" = $'unpack\nunpack'

# ── Reference and its cache ────────────────────────────────────
job_built="reference for exp1 at $job_pin built and run"
job_cached="reference for exp1 at $job_pin is cached for this compiler and CPU"
job_ready="exp1/input/single/$job_pin"
fresh_job cache
expect_job "J1 reference built in an empty work directory" 0 ready "$job_ready" ref "$job_built" run_job ref "$job_pin"
expect_accept "job: J1 fingerprint and entry recorded" kept_job 1 exp1/input/single
expect_accept "job: references checked for disabled packages have a distinct fingerprint" \
  grep -Fxq "genmake2: reject disabled packages" "$job_dir/cache/$job_pin"/*/fingerprint
expect_accept "job: cached runs require successful preparation" \
  grep -Fxq 'prepare_run: check exit status' "$job_dir/cache/$job_pin"/*/fingerprint
expect_job "J2 same fingerprint, reference reused" 0 ready "$job_ready" "" "$job_cached" run_job ref "$job_pin"
# Each change stays in place for the next case, so every case differs from the
# recorded fingerprint in one item only.
JOB_COMPILER=14.1.0
expect_job "J3 other compiler version, rebuilt" 0 ready "$job_ready" ref "$job_built" run_job ref "$job_pin"
JOB_CPU="Fixture CPU 2"
expect_job "J3 other CPU model, rebuilt" 0 ready "$job_ready" ref "$job_built" run_job ref "$job_pin"
job_flags="-ieee"
expect_job "J3 other genmake2 options, rebuilt" 0 ready "$job_ready" ref "$job_built" run_job ref "$job_pin"
job_optfile=fixture_b
expect_job "J3 other optfile, rebuilt" 0 ready "$job_ready" ref "$job_built" run_job ref "$job_pin"
expect_accept "job: J3 genmake2 got the optfile and the extra options" test "$(tail -n 1 "$JOB_OPTIONS")" = \
  "options: -mods=../code -of=../../../tools/build_options/fixture_b -ieee"
# The word without a dash changes the fingerprint and makes genmake2 fail, so
# make is never reached and no build is counted.
expect_job "J7 rebuild of a cached reference fails" 2 unavailable "the reference build or run failed" "" \
  "build failed in
unrecognized argument: ieee" submit_job "$job_dir" exp1 "$job_pin" "$job_pin" fixture_b 2 ref ieee
expect_accept "job: L4 L8 one entry per fingerprint, none for the failed one" kept_job 5 exp1/input/single{,,,,}
JOB_COMPILER=13.3.0 JOB_CPU="Fixture CPU 1" job_flags="" job_optfile=fixture_a
expect_job "L4 first fingerprint again, reused" 0 ready "$job_ready" "" "$job_cached" run_job ref "$job_pin"

# ── Candidates ─────────────────────────────────────────────────
fresh_job compare
expect_job "J4 candidate reproduces the pin" 0 PASS \
  "candidate $job_same reproduces pin $job_pin — compare: 1 monitor lines and 4 files identical." \
  "ref cand" "$job_built
oracle: removed the checkouts of this job" run_job compare "$job_same"
job_kept="$job_out/verdict"
expect_accept "job: L1 fingerprint and entry kept" kept_job 1 exp1/input/single
job_entry=$(cd "$job_dir" && echo "cache/$job_pin"/*/exp1/input/single)
expect_accept "job: L2 the entry is the run directory without its links" test \
  "$(LC_ALL=C ls -A "$job_dir/$job_entry" | paste -sd ' ' -)" = \
  ".gitignore Eta.0000000010.data Eta.0000000010.meta output.txt stderr.txt"
expect_job "J10 reference cached, only the candidate built" 0 PASS "reproduces pin" cand \
  "$job_cached" run_job compare "$job_same"
expect_job "J10 same candidate once more, only the candidate rebuilt" 0 PASS "reproduces pin" cand \
  "$job_cached" run_job compare "$job_same"
expect_job "J5 candidate with another output" 1 FAIL "candidate $job_different differs from pin $job_pin" cand \
  "output.txt  line 2 differs: expected b'%MON eta_max = 1.25\n', got b'%MON eta_max = 1.26\n'
Eta.0000000010.data  file differs byte-for-byte" run_job compare "$job_different"
expect_accept "job: J13 verdict of the previous candidate kept" grep -qx PASS "$job_kept"
# The comparator reaches no conclusion, whatever its exit status. C2 is the real one
# cut off inside its own headline, which python3 then echoes, indented. C5 does
# conclude, then crashes.
job_undecided="exp1: the comparator could not compare the runs"
job_headline="compare: candidate does not reproduce the reference"
expect_job "C1 empty comparator" 2 ERROR "$job_undecided" cand "" stand_in_job ""
expect_job "C2 comparator cut off in its headline" 2 ERROR "$job_undecided" cand "SyntaxError
$job_headline" stand_in_job "$(sed "/$job_headline/q" "$job_comparator" | sed '$s/reference (.*/reference (/')"
job_text="compare: 1 monitor lines and 2 of 3 files identical."
expect_job "C3 exit 0 without a conclusion" 2 ERROR "$job_undecided" cand "$job_text" stand_in_job "print('$job_text')"
expect_job "C4 exit 1 without a conclusion" 2 ERROR "$job_undecided" cand "stand-in: stopped" \
  stand_in_job "raise SystemExit('stand-in: stopped')"
expect_job "C5 crash after the conclusion" 1 FAIL "files=unknown — exp1: candidate $job_same differs from pin $job_pin" cand "RuntimeError" \
  stand_in_job "print('stand-in: a warning\n$job_headline (1 differences):', flush=True); raise RuntimeError"
# Each of these misses one condition of the verdict: the exit status for a real text
# (C6, C7), the last line (C8), the monitor line count (C9).
job_text="compare: 1 monitor lines and 2 files identical."
expect_job "C6 identical, but exit 1" 2 ERROR "$job_undecided" cand "$job_text" \
  stand_in_job "print('$job_text'); raise SystemExit(1)"
expect_job "C7 differences, but exit 0" 2 ERROR "$job_undecided" cand "$job_headline (1 differences):" \
  stand_in_job "print('$job_headline (1 differences):')"
expect_job "C8 identical, but not in the last line" 2 ERROR "$job_undecided" cand "$job_text
stand-in: one more line" stand_in_job "print('$job_text\nstand-in: one more line')"
job_text="compare: no monitor lines and 2 files identical."
expect_job "C9 identical without a monitor line count" 2 ERROR "$job_undecided" cand "$job_text" \
  stand_in_job "print('$job_text')"
# Exit 0, but the only line misses one part of the "identical" sentence's pattern.
inexact_job() {
  expect_job "$1" 2 ERROR "$job_undecided" cand "$2" stand_in_job "print('$2')"
}
inexact_job "C10 identical, after other text" "x compare: 1 monitor lines and 2 files identical."
inexact_job "C11 identical, before other text" "compare: 1 monitor lines and 2 files identical. x"
inexact_job "C12 identical, no full stop" "compare: 1 monitor lines and 2 files identical!"
inexact_job "C13 identical, monitor line count empty" "compare:  monitor lines and 2 files identical."
inexact_job "C14 identical, file count empty" "compare: 1 monitor lines and  files identical."
# A warning may precede the last line. Neither conclusion is valid on exit 2.
job_text="compare: 12 monitor lines and 34 files identical."
expect_job "C15 identical on the last line after a warning" 0 PASS \
  "files=34 — exp1: candidate $job_same reproduces pin $job_pin — $job_text" cand "stand-in: a warning
$job_text" stand_in_job "print('stand-in: a warning\n$job_text')"
expect_job "C16 differences, but exit 2" 2 ERROR "$job_undecided" cand "$job_headline (1 differences):" \
  stand_in_job "print('$job_headline (1 differences):'); raise SystemExit(2)"
expect_job "C17 identical, but exit 2" 2 ERROR "$job_undecided" cand "$job_text" \
  stand_in_job "print('$job_text'); raise SystemExit(2)"
expect_job "C18 paired files counted independently of differences" 1 FAIL "files=12 — exp1:" cand "3 differences" \
  stand_in_job "print('$job_headline (3 differences): 12 files compared'); raise SystemExit(1)"
expect_job "J6 candidate does not build" 1 FAIL "the candidate build or run failed" cand \
  "build failed in
stub make: broken.F does not compile" run_job compare "$job_broken"
expect_job "J8 candidate does not end normally" 1 FAIL "the candidate build or run failed" cand \
  "run did not end normally in
fixture crash
!build failed in" run_job compare "$job_crash"
expect_job "J11 candidate without input/" 2 ERROR "could not check out the candidate $job_no_input" "" \
  "has no code/ and input/ directory at $job_no_input" run_job compare "$job_no_input"
expect_job "J12 candidate with a pipe" 2 ERROR \
  "exp1: the comparator could not compare the runs" cand \
  "not a regular file: pipe" run_job compare "$job_pipe"
expect_job "J14 prepare_run changes the output" 1 FAIL "candidate $job_prepare differs from pin $job_pin" cand \
  "output.txt  line 3 differs:
%MON prepared = 7" run_job compare "$job_prepare"
job_missing=1234567890123456789012345678901234567890
expect_job "L14 candidate not in the repository" 2 ERROR "could not check out the candidate $job_missing" "" \
  "!has no code/ and input/ directory" run_job compare "$job_missing"
expect_job "L14 pin not in the repository" 2 ERROR \
  "could not read tools/build_options/fixture_a at the oracle pin $job_missing" "" \
  "!has no code/ and input/ directory" submit_job "$job_dir" exp1 "$job_missing" "$job_same" fixture_a 2 compare ""

# ── Wrong arguments, broken reference ──────────────────────────
expect_job "J9 unknown mode" 2 none "" "" 'unknown mode "both"' run_job both "$job_same"
fresh_job arguments
expect_job "J9 missing argument" 2 none "" "" "usage: job.sh DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS" \
  submit_job "$job_dir" exp1 "$job_pin" "$job_pin" fixture_a 2 ref
fresh_job broken-pin
expect_job "J7 reference does not build" 2 unavailable "the reference build or run failed" ref "build failed in" \
  submit_job "$job_dir" exp1 "$job_broken" "$job_broken" fixture_a 2 ref ""
expect_accept "job: J7 L8 nothing cached" test ! -e "$job_dir/cache"

# ── genmake2 disabled an enabled package ───────────────────────
fresh_job disabled
job_reason="genmake2 disabled packages: mnc"
expect_job "disabled package in reference" 2 ERROR "$job_reason" "" "$job_reason" \
  submit_job "$job_dir" exp1 "$job_disabled" "$job_same" fixture_a 2 compare ""
expect_job "disabled package during preparation" 2 unavailable "$job_reason" "" "" \
  submit_job "$job_dir" exp1 "$job_disabled" "$job_disabled" fixture_a 2 ref ""
expect_accept "job: disabled package left no reference" test ! -d "$job_dir/cache"
expect_job "disabled package in candidate" 1 FAIL "$job_reason" ref "$job_reason" run_job compare "$job_disabled"
expect_accept "job: disabled builds stopped before make depend" test ! -e "$JOB_BUILDS.unchecked"
for job_case in multi stderr failed missing empty unreadable; do
  candidate_job "genmake-$job_case" code/genmake-case "$job_case"
  fresh_job "genmake-$job_case"
  case "$job_case" in
    multi) job_reason="genmake2 disabled packages: mnc, profiles, obsfit" ;;
    stderr) job_reason="genmake2 disabled packages: profiles" ;;
    failed) job_reason="genmake2 disabled packages: mnc" ;;
    *) job_reason="cannot read genmake.out" ;;
  esac
  expect_job "genmake.out $job_case candidate" 1 FAIL "$job_reason" ref "$job_reason" run_job compare "$job_sha"
  expect_job "genmake.out $job_case reference" 2 ERROR "$job_reason" "" "$job_reason" \
    submit_job "$job_dir" exp1 "$job_sha" "$job_same" fixture_a 2 compare ""
done
expect_accept "job: invalid generator output stopped before make depend" test ! -e "$JOB_BUILDS.unchecked"

# ── Cache entries ──────────────────────────────────────────────
fresh_job unreadable
expect_job "L15 reference output cannot be copied" 2 unavailable "could not copy the reference output to the cache" ref "" \
  submit_job "$job_dir" exp1 "$job_unreadable" "$job_unreadable" fixture_a 2 ref ""
expect_accept "job: L15 no entry" test -z "$(find "$job_dir/cache" -name single)"
fresh_job subdirectory
expect_job "L16 subdirectory in the reference output" 1 FAIL "files=4 — exp1: candidate $job_pin differs from pin" "ref cand" \
  "nested/value  file missing from the candidate run" submit_job "$job_dir" exp1 "$job_subdirectory" "$job_pin" fixture_a 2 compare ""
fresh_job foreign
job_foreign="${job_entry%/*}/.tmp.other"
mkdir -p "$job_dir/$job_foreign" && echo "%MON eta_max = 9" > "$job_dir/$job_foreign/output.txt"
expect_job "L10 unfinished entry, not used" 0 PASS "reproduces pin" "ref cand" "$job_built" run_job compare "$job_same"
mkdir "$job_dir/src/job.other"
job_foreign="src/job.other
$job_foreign"
expect_job "L13 directory of another job, kept" 0 PASS "reproduces pin" cand "$job_cached" run_job compare "$job_same"

# The layout before the cache: neither read nor removed.
job_old="$job_root/old"
mkdir -p "$job_old/state/exp1" "$job_old/src/ref-$job_pin/verification/exp1/run" "$job_old/jobs/exp1/$job_same"
cp "$job_dir/${job_entry%/exp1/*}/fingerprint" "$job_old/state/exp1/ref-$job_pin.env"
echo "%MON eta_max = 9" > "$job_old/src/ref-$job_pin/verification/exp1/run/output.txt"
printf 'FAIL\nold\n' > "$job_old/jobs/exp1/$job_same/verdict"
fresh_job old-layout
cp -R "$job_old/." "$job_dir/"
job_foreign="src/ref-$job_pin"
expect_job "L12 old layout, not used" 0 PASS "reproduces pin" "ref cand" "$job_built" run_job compare "$job_same"
for dir in state src "jobs/exp1/$job_same"; do
  expect_accept "job: L12 old ${dir%%/*}/ kept" diff -r "$job_old/$dir" "$job_dir/$dir"
done

# ── Concurrent jobs ────────────────────────────────────────────
# pair_job EXP CAND EXP CAND — two jobs at once; their statuses go to $job_rc1, $job_rc2.
pair_job() {
  start_job "$1" "$2"
  job_pid=$!
  start_job "$3" "$4"
  wait $!
  job_rc2=$?
  wait "$job_pid"
  job_rc1=$?
}
fresh_job two-candidates
pair_job exp1 "$job_same" exp1 "$job_different"
expect_job "L5 two candidates at once, the one that reproduces" 0 PASS "candidate $job_same reproduces pin" "" \
  "$job_built" ended_job exp1 "$job_same" "$job_rc1"
expect_job "L5 two candidates at once, the one that differs" 1 FAIL "candidate $job_different differs from pin" "" \
  "$job_built" ended_job exp1 "$job_different" "$job_rc2"
expect_accept "job: L5 one entry" kept_job 1 exp1/input/single
expect_accept "job: L5 four builds" test "$(sort "$job_meet/builds" | paste -sd ' ' -)" = "cand cand ref ref"
fresh_job two-experiments
pair_job exp1 "$job_different" exp2 "$job_different"
expect_job "L6 two experiments at once, the one that differs" 1 FAIL "exp1: candidate $job_different differs" "" \
  "$job_built" ended_job exp1 "$job_different" "$job_rc1"
expect_job "L6 two experiments at once, the one that reproduces" 0 PASS "exp2: candidate $job_different reproduces" "" \
  "reference for exp2 at $job_pin built and run" ended_job exp2 "$job_different" "$job_rc2"
expect_accept "job: L6 two entries" kept_job 1 exp1/input/single exp2/input/single

fresh_job terminated
start_job exp1 "$job_same"
tries=0
until ls "$job_meet"/ref.* > /dev/null 2>&1; do
  [ "$tries" -lt "$JOB_TRIES" ] || { echo "FATAL: L11 timed out waiting for the reference build" >&2; exit 1; }
  tries=$((tries + 1))
  sleep 0.2
done
kill -TERM $!
sleep 0.5 # without its TERM handler, job.sh is deleting the checkout now
touch "$job_meet/ref.release"
wait $!
expect_job "L11 terminated during the reference build" 143 none "" "" "removed the checkouts" \
  ended_job exp1 "$job_same" $?
expect_accept "job: L11 the checkout outlived the build" grep -qx ref "$job_meet/released"
expect_accept "job: L11 nothing cached" test ! -e "$job_dir/cache"
