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
#   JOB_MODEL     the fake model; every build links to this one file, because
#                 macOS takes 0.4 s to check each new executable on its first run
export JOB_COMPILER=13.3.0 JOB_CPU="Fixture CPU 1" JOB_BUILDS="$job_root/builds" JOB_MODEL="$job_root/mitgcmuv"
cat > "$job_tools/make" <<'STUB'
#!/bin/sh
case "${0##*/} ${1:-}" in
  "gfortran --version") printf 'GNU Fortran (fixture) %s\nsecond line\n' "$JOB_COMPILER" ;;
  "lscpu ") printf 'Architecture:   fixture\nModel name:     %s\n' "$JOB_CPU" ;;
  "sha1sum ") cksum ;;
  "make depend") [ -f Makefile ] && touch .depend ;;
  "make -j"*)
    case "$PWD" in
      */src/ref-*) echo ref >> "$JOB_BUILDS" ;;
      */src/cand-*) echo cand >> "$JOB_BUILDS" ;;
    esac
    [ -f .depend ] || exit 2
    if [ -f ../code/broken.F ]; then
      echo "stub make: broken.F does not compile"
      exit 2
    fi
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
# unknown_output and prepared.log switch on one behaviour each.
cat > "$JOB_MODEL" <<'FAKE'
#!/bin/sh
echo "ran in $PWD"
echo "%MON eta_max = $(cat data)"
[ ! -f prepared.log ] || echo "%MON prepared = $(cat prepared.log)"
cat data > Eta.0000000010.data
echo " nDims = [   2 ];" > Eta.0000000010.meta
[ ! -f unknown_output ] || echo "netcdf" > diag.nc
if [ -f crash ]; then
  echo "fixture crash" >&2
  exit 1
fi
echo "PROGRAM MAIN: Execution ended Normally"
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
echo "1.25" > "$job_exp/input/data"
for dir in build run; do printf '*\n!.gitignore\n' > "$job_exp/$dir/.gitignore"; done
echo "FFLAGS=-O2" > "$job_source/tools/build_options/fixture_a"
echo "FFLAGS=-O3" > "$job_source/tools/build_options/fixture_b"
# Like the real one, the fake genmake2 rejects an argument that is not an option,
# also an empty one. Its Makefile records the options it was called with.
cat > "$job_source/tools/genmake2" <<'FAKE'
#!/bin/sh
[ "$1" = -mods=../code ] && [ -f "${2#-of=}" ] || exit 1
options="$*"
shift 2
for option in "$@"; do
  case "$option" in
    -*) ;;
    *) echo "Error: unrecognized argument: $option"; exit 1 ;;
  esac
done
echo "options: $options" > Makefile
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
# candidate_job BRANCH FILE LINE... — the pin with FILE, under exp1/, holding LINEs.
candidate_job() {
  job_git checkout --quiet pin
  printf '%s\n' "${@:3}" > "$job_exp/$2"
  [ "${2##*/}" != prepare_run ] || chmod +x "$job_exp/$2"
  commit_job "$1"
}
candidate_job same code/NOTES "no effect on the output"
job_same=$job_sha
candidate_job different input/data "1.26"
job_different=$job_sha
candidate_job broken code/broken.F "      BROKEN"
job_broken=$job_sha
candidate_job crash input/crash "yes"
job_crash=$job_sha
candidate_job unknown input/unknown_output "yes"
job_unknown=$job_sha
candidate_job prepare input/prepare_run '#!/bin/sh' 'echo 7 > prepared.log'
job_prepare=$job_sha
job_git checkout --quiet pin
job_git rm -r --quiet verification/exp1/input
commit_job no-input
job_no_input=$job_sha

# ── Helpers ────────────────────────────────────────────────────
# fresh_job NAME — an empty work directory, $job_dir, holding only repo.git.
fresh_job() {
  job_dir="$job_root/$1"
  mkdir "$job_dir"
  git clone --quiet --bare "$job_source" "$job_dir/repo.git" || exit 1
}

# submit_job DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS — prepare the job
# directory, $job_out, as hpc.sh does on the cluster, then run job.sh with these
# arguments. /bin/bash is what its first line names: 3.2 on macOS.
submit_job() {
  job_out="$1/jobs/$2/$4"
  mkdir -p "$job_out" && cp "$fx/scripts/oracle/compare-runs.py" "$job_out/" || return 125
  rm -f "$job_out/verdict"
  (cd "$1" && env PATH="$job_tools:$PATH" /bin/bash "$fx/scripts/oracle/job.sh" "$@")
}

# run_job MODE CAND — submit_job with the settings of the current case.
job_optfile=fixture_a
job_flags=""
run_job() {
  submit_job "$job_dir" exp1 "$job_pin" "$2" "$job_optfile" 2 "$1" "$job_flags"
}

# expect_job NAME STATUS VERDICT DETAIL BUILDS TEXTS CMD... — CMD must exit with
# exactly STATUS, record VERDICT as the first line of the verdict file and DETAIL
# within the second (VERDICT "none": no such file), build exactly BUILDS ("ref",
# "cand", "ref cand" or "") and print every line of TEXTS, each as a substring.
# A line of TEXTS that starts with "!" must not be printed.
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
    got=$(sed -n 1p "$job_out/verdict" 2>&1)
    [ "$got" = "$want_verdict" ] || why="$why; verdict \"$got\", expected \"$want_verdict\""
    got=$(sed -n 2p "$job_out/verdict" 2>&1)
    case "$got" in *"$want_detail"*) ;; *) why="$why; detail \"$got\" lacks \"$want_detail\"" ;; esac
  fi
  got=$(paste -sd ' ' "$JOB_BUILDS")
  [ "$got" = "$want_builds" ] || why="$why; built \"$got\", expected \"$want_builds\""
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

# ── Reference and its cache ────────────────────────────────────
job_built="reference for exp1 at $job_pin built and run"
job_cached="reference for exp1 at $job_pin is cached for this compiler and CPU"
job_ready="reference for exp1 at $job_pin is ready"
fresh_job cache
expect_job "J1 reference built in an empty work directory" 0 PASS "$job_ready" ref "$job_built" run_job ref "$job_pin"
expect_accept "job: J1 fingerprint recorded" test -s "$job_dir/state/exp1/ref-$job_pin.env"
expect_job "J2 same fingerprint, reference reused" 0 PASS "$job_ready" "" "$job_cached" run_job ref "$job_pin"
# Each change stays in place for the next case, so every case differs from the
# recorded fingerprint in one item only.
JOB_COMPILER=14.1.0
expect_job "J3 other compiler version, rebuilt" 0 PASS "$job_ready" ref "$job_built" run_job ref "$job_pin"
JOB_CPU="Fixture CPU 2"
expect_job "J3 other CPU model, rebuilt" 0 PASS "$job_ready" ref "$job_built" run_job ref "$job_pin"
job_flags="-ieee"
expect_job "J3 other genmake2 options, rebuilt" 0 PASS "$job_ready" ref "$job_built" run_job ref "$job_pin"
job_optfile=fixture_b
expect_job "J3 other optfile, rebuilt" 0 PASS "$job_ready" ref "$job_built" run_job ref "$job_pin"
job_ref_exp="$job_dir/src/ref-$job_pin/verification/exp1"
expect_accept "job: J3 genmake2 got the optfile and the extra options" grep -qxF -- \
  "options: -mods=../code -of=../../../tools/build_options/fixture_b -ieee" "$job_ref_exp/build/Makefile"
rm "$job_ref_exp/run/output.txt"
expect_job "J2 same fingerprint but no reference output, rebuilt" 0 PASS "$job_ready" ref "$job_built" \
  run_job ref "$job_pin"
# The word without a dash changes the fingerprint and makes genmake2 fail, so
# make is never reached and no build is counted.
expect_job "J7 rebuild of a cached reference fails" 2 ERROR "the reference build or run failed" "" \
  "build failed in
unrecognized argument: ieee" submit_job "$job_dir" exp1 "$job_pin" "$job_pin" fixture_b 2 ref ieee
expect_accept "job: J7 the old fingerprint is gone" test ! -e "$job_dir/state/exp1/ref-$job_pin.env"

# ── Candidates ─────────────────────────────────────────────────
fresh_job compare
expect_job "J4 candidate reproduces the pin" 0 PASS \
  "candidate $job_same reproduces pin $job_pin — compare: 1 monitor lines and 2 state files identical." \
  "ref cand" "$job_built" run_job compare "$job_same"
job_kept="$job_out/verdict"
expect_job "J10 reference cached, only the candidate built" 0 PASS "reproduces pin" cand \
  "$job_cached" run_job compare "$job_same"
touch "$job_dir/src/cand-$job_same/marker"
expect_job "J10 same candidate once more, only the candidate rebuilt" 0 PASS "reproduces pin" cand \
  "$job_cached" run_job compare "$job_same"
expect_accept "job: J10 the candidate was checked out again" test ! -e "$job_dir/src/cand-$job_same/marker"
expect_job "J5 candidate with another output" 1 FAIL "candidate $job_different differs from pin $job_pin" cand \
  "monitor line 1 differs: expected \"%MON eta_max = 1.25\", got \"%MON eta_max = 1.26\"
Eta.0000000010.data  state file differs byte-for-byte" run_job compare "$job_different"
expect_accept "job: J13 checkout of the previous candidate removed" test ! -e "$job_dir/src/cand-$job_same"
expect_accept "job: J13 verdict of the previous candidate kept" grep -qx PASS "$job_kept"
expect_job "J6 candidate does not build" 1 FAIL "the candidate build or run failed" cand \
  "build failed in
stub make: broken.F does not compile" run_job compare "$job_broken"
expect_job "J8 candidate does not end normally" 1 FAIL "the candidate build or run failed" cand \
  "run did not end normally in
fixture crash
!build failed in" run_job compare "$job_crash"
expect_job "J11 candidate without input/" 2 ERROR "could not check out the candidate $job_no_input" "" \
  "has no code/ and input/ directory at $job_no_input" run_job compare "$job_no_input"
expect_job "J12 candidate with an unknown output file" 2 ERROR \
  "exp1: the comparator could not compare the runs" cand \
  "unrecognized output files
diag.nc  matches neither" run_job compare "$job_unknown"
expect_job "J14 prepare_run changes the output" 1 FAIL "candidate $job_prepare differs from pin $job_pin" cand \
  "monitor line count: expected \"1\", got \"2\"" run_job compare "$job_prepare"
expect_accept "job: J14 prepare_run ran in the run directory" \
  test -f "$job_dir/src/cand-$job_prepare/verification/exp1/run/prepare_run.log"

# ── Wrong arguments, broken reference ──────────────────────────
expect_job "J9 unknown mode" 2 ERROR 'unknown mode "both"' "" "$job_cached" run_job both "$job_same"
fresh_job arguments
expect_job "J9 seven arguments" 2 none "" "" "usage: job.sh DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS" \
  submit_job "$job_dir" exp1 "$job_pin" "$job_pin" fixture_a 2 ref
fresh_job broken-pin
expect_job "J7 reference does not build" 2 ERROR "the reference build or run failed" ref "build failed in" \
  submit_job "$job_dir" exp1 "$job_broken" "$job_broken" fixture_a 2 ref ""
expect_accept "job: J7 no fingerprint recorded" test ! -e "$job_dir/state/exp1/ref-$job_broken.env"
