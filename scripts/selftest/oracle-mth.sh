# shellcheck shell=bash disable=SC2154  # sourced after oracle-job.sh
# Different layouts per input and per revision. Inspect the launch outside the
# comparison tree so the two sides cannot agree simply by making the same error.
job_git checkout --quiet pin
touch "$job_exp/code/inspect-threads"
mkdir "$job_exp/input.Patch"
echo ordinary > "$job_exp/input/eedata"
echo alternate > "$job_exp/input.Patch/eedata"
echo decoy > "$job_exp/input.Patch/data.exch2.mpi"
printf '# main\n &EEPARMS\n nTx=1,\n nTy=2,\n &\n' > "$job_exp/input/eedata.mth"
commit_job mth-primary
mth_primary=$job_sha
printf '# reference\n# nTy=9,\n &EEPARMS\n nTx = 2,\n nTy=3 , ! rows\n &\n' > "$job_exp/input.Patch/eedata.mth"
commit_job mth
mth_pin=$job_sha
printf '# candidate\n &EEPARMS\n nTy=02,\n\tnTx = 4,\n &\n' > "$job_exp/input.Patch/eedata.mth"
commit_job mth-candidate
mth_other=$job_sha
job_git rm -q verification/exp1/input/eedata.mth
commit_job mth-patch-only
mth_patch=$job_sha

mth_change() {
  job_base=mth candidate_job "mth-$1" "${@:2}"
}
mth_change late input/late_exit yes
mth_late=$job_sha
mth_change early input/missing_end yes
mth_early=$job_sha
mth_change swapped input/prepare_run '#!/bin/sh' 'rm eedata && ln -s ../input.Patch/eedata.mth eedata'
mth_swapped=$job_sha
mth_change damaged input/prepare_run '#!/bin/sh' 'echo invalid > eedata'
mth_damaged=$job_sha
mth_change export .gitattributes 'input.Patch/eedata.mth export-ignore'
mth_excluded=$job_sha
mth_change hidden .gitattributes 'input/eedata.mth export-ignore'
mth_hidden=$job_sha
job_git checkout --quiet mth
job_git mv verification/exp1/input.Patch/eedata.mth verification/exp1/input.Patch/EEdata.mth
commit_job mth-wrong-name
mth_wrong_case=$job_sha
job_git checkout --quiet mth
rm "$job_exp/input.Patch/eedata.mth"
ln -s ../input/eedata.mth "$job_exp/input.Patch/eedata.mth"
commit_job mth-linked
mth_link=$job_sha
mth_change boundary input/eedata.mth ' nTx=2147483647,' ' nTy=1,'
mth_max=$job_sha
mth_invalid=()
for mth_bad in '' ' nTx=1,' ' nTy=2,' $' nTx=0,\n nTy=2,' $' nTx=-2,\n nTy=-3,' \
    $' nTx=2+2,\n nTy=2,' $' nTx=1073741824,\n nTy=2,' $' nTx=2,\n nTx=1,\n nTy=2,'; do
  mth_change "invalid-${#mth_invalid[@]}" input.Patch/eedata.mth "$mth_bad"
  mth_invalid+=("$job_sha")
done
job_git checkout --quiet pin
fresh_job threads

# mth_job INPUT PIN CAND [MODE] [RUNMODE]. Check unset OpenMP settings and
# inherited settings, which must be replaced only for mth.
mth_job() {
  local OMP_NUM_THREADS OMP_STACKSIZE
  if [ "$1" = Patch ]; then
    export OMP_NUM_THREADS=9 OMP_STACKSIZE=8M
  else
    unset OMP_NUM_THREADS OMP_STACKSIZE
  fi
  job_input=$1 job_runmode=${5:-mth} \
    submit_job "$job_dir" exp1 "$2" "$3" fixture_a 2 "${4:-compare}" "-ieee"
}

mth_missing() {
  local label=$1 set_name=$2 detail=$3 bad=$4
  expect_job "mth $label reference" 2 ERROR "$detail at $bad" "" "" mth_job "$set_name" "$bad" "$mth_other"
  expect_job "mth $label candidate" 2 ERROR "$detail at $bad" "" "" mth_job "$set_name" "$mth_pin" "$bad"
}
mth_missing_sets() {
  mth_missing "no primary $1" input 'missing input/eedata.mth' "$mth_patch"
  mth_missing "only alternate $1" Patch 'missing input/eedata.mth' "$mth_patch"
  mth_missing "no alternate $1" Patch 'missing input.Patch/eedata.mth' "$mth_primary"
}
: > "$JOB_BUILDS.threads"
: > "$JOB_OPTIONS"
mth_missing_sets cold
mth_missing "wrong case" Patch 'missing input.Patch/eedata.mth' "$mth_wrong_case"
mth_missing "linked to primary" Patch 'missing input.Patch/eedata.mth' "$mth_link"
mth_missing "alternate excluded" Patch 'missing input.Patch/eedata.mth' "$mth_excluded"
mth_missing "main excluded" Patch 'missing input/eedata.mth' "$mth_hidden"
expect_job "mth missing during preparation" 2 unavailable "input.Patch/eedata.mth" "" "" \
  mth_job Patch "$mth_primary" "$mth_primary" ref
for mth_bad in "${mth_invalid[@]}"; do
  mth_missing "invalid $mth_bad" Patch 'invalid input.Patch/eedata.mth' "$mth_bad"
done
expect_accept "mth ineligible combinations never invoke genmake2" test ! -s "$JOB_OPTIONS"
expect_accept "mth ineligible combinations never start the model" test ! -s "$JOB_BUILDS.threads"

expect_job "mth main with ordinary eedata present" 0 PASS "input=input runmode=mth" "ref cand" \
  "compare: 1 monitor lines and 4 files identical." mth_job input "$mth_pin" "$mth_other"
mth_options='-mods=../code -of=../../../tools/build_options/fixture_a -omp -ieee'
expect_accept "mth compiler flags on both sides" test "$(cat "$JOB_OPTIONS")" = "$(printf 'options: %s\n' "$mth_options" "$mth_options")"
expect_accept "mth main launch" test "$(cat "$JOB_BUILDS.threads")" = '2 400M ../input/eedata.mth # main
2 400M ../input/eedata.mth # main'
expect_accept "mth worker stack in fingerprint" grep -Fxq 'OMP_STACKSIZE=400M' "$job_dir/cache/$mth_pin"/*/fingerprint
: > "$JOB_BUILDS.threads"
expect_job "mth alternate per revision" 0 PASS "input=Patch runmode=mth" "ref cand" \
  "ref mth OMP_NUM_THREADS=6 OMP_STACKSIZE=400M
cand mth OMP_NUM_THREADS=8 OMP_STACKSIZE=400M" \
  mth_job Patch "$mth_pin" "$mth_other"
expect_accept "mth alternate launch" test "$(cat "$JOB_BUILDS.threads")" = '6 400M ../input.Patch/eedata.mth # reference
8 400M ../input.Patch/eedata.mth # candidate'
expect_job "mth warm alternate" 0 PASS "files=4" cand "is cached" mth_job Patch "$mth_pin" "$mth_other"
expect_job "mth warm preparation" 0 ready "exp1/Patch/mth/$mth_pin" "" "is cached" mth_job Patch "$mth_pin" "$mth_pin" ref
# Even a preexisting output directory must not hide an inapplicable pin.
for mth_stale in "$mth_primary" "$mth_patch" "$mth_excluded" "$mth_hidden" "${mth_invalid[0]}"; do
  expect_accept "mth seed stale cache $mth_stale" cp -R "$job_dir/cache/$mth_pin" "$job_dir/cache/$mth_stale"
done
mth_missing_sets warm
mth_missing "warm alternate excluded" Patch 'missing input.Patch/eedata.mth' "$mth_excluded"
mth_missing "warm main excluded" Patch 'missing input/eedata.mth' "$mth_hidden"
mth_missing "warm invalid" Patch 'invalid input.Patch/eedata.mth' "${mth_invalid[0]}"

: > "$JOB_BUILDS.threads"
: > "$JOB_OPTIONS"
expect_job "mth does not alter single" 0 PASS "runmode=single" "ref cand" "" mth_job Patch "$mth_pin" "$mth_other" compare single
expect_accept "single still uses the ordinary eedata" test "$(cat "$JOB_BUILDS.threads")" = '9 8M ../input.Patch/eedata alternate
9 8M ../input.Patch/eedata alternate'
expect_exact "single fingerprint excludes the worker stack" 1 "" \
  grep -F 'OMP_STACKSIZE=' "$job_dir/cache/$mth_pin"/*/exp1/Patch/single/../../../fingerprint
mth_regular='options: -mods=../code -of=../../../tools/build_options/fixture_a -ieee'
expect_accept "single has no OpenMP flag" test "$(cat "$JOB_OPTIONS")" = "$mth_regular
$mth_regular"
expect_accept "mth separate cache" grep -Fxq "run mode: mth" "$job_dir/cache/$mth_pin"/*/exp1/input/mth/../../../fingerprint
: > "$JOB_BUILDS.threads"
expect_job "mth largest signed thread count" 0 PASS "files=4" cand "" mth_job input "$mth_pin" "$mth_max"
expect_accept "mth maximum launch" test "$(cat "$JOB_BUILDS.threads")" = '2147483647 400M ../input/eedata.mth  nTx=2147483647,'

# Record the actual argument to the comparator, then invoke it unchanged.
mth_trace() {
  local -x JOB_COMPARATOR=$job_comparator
  local job_comparator="$job_root/trace.py"
  cat > "$job_comparator" <<'PY'
import os, runpy, sys
print("invoked comparator in", sys.argv[1])
runpy.run_path(os.environ["JOB_COMPARATOR"], run_name="__main__")
PY
  mth_job input "$mth_pin" "$mth_other"
}
expect_job "mth passed to comparator" 0 PASS "files=4" cand "invoked comparator in mth" mth_trace
for mth_failure in late early swapped damaged; do
  case "$mth_failure" in
    late) mth_failure_sha=$mth_late mth_reason="mth exit 17" ;;
    early) mth_failure_sha=$mth_early mth_reason="no normal end in output.txt" ;;
    swapped) mth_failure_sha=$mth_swapped mth_reason="unexpected eedata" ;;
    damaged) mth_failure_sha=$mth_damaged mth_reason="unexpected eedata" ;;
  esac
  expect_job "mth $mth_failure candidate" 1 FAIL "candidate build or run failed" cand "$mth_reason" \
    mth_job input "$mth_pin" "$mth_failure_sha"
  expect_job "mth $mth_failure reference" 2 ERROR "reference build or run failed" ref "$mth_reason" \
    mth_job input "$mth_failure_sha" "$mth_other"
done
