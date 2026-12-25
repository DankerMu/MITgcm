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
expect_exact "single fingerprint excludes LSR ordering" 1 "" \
  grep -F 'LSR messages:' "$job_dir/cache/$mth_pin"/*/exp1/Patch/single/../../../fingerprint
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

# Standalone OpenMP callers. Model sources and executables never run here.
# Like genmake2, use .for if the filesystem treats .F and .f as one file.
job_git checkout --quiet mth
echo input > "$job_exp/input/data"
echo input.Patch > "$job_exp/input.Patch/data"
printf ' nTx=3,\n nTy=1,\n' > "$job_exp/input.Patch/eedata.mth"
cat > "$job_exp/code/lsr.mk" <<'MAKE'
DEFINES = -DFIXTURE $(if $(wildcard ../code/quiet),-DQUIET) $(if $(wildcard ../code/extra),-DEXTRA)
suffix := $(shell if test -f driver.f; then echo for; else echo f; fi)
messages: driver.$(suffix) seaice_lsr.$(suffix) lsr.$(suffix)
	gfortran -fopenmp -fimplicit-none -o $@ $^
%.$(suffix): %.F
	cpp -traditional -P $(DEFINES) < $< > $@
MAKE
cat > "$job_exp/code/driver.F" <<'FORTRAN'
      PROGRAM MESSAGES
      USE omp_lib
      INTEGER id, i
      IF (OMP_GET_DYNAMIC()) STOP 12
      OPEN(27,FILE='STDERR.0000')
C$OMP PARALLEL PRIVATE(id,i)
      id = OMP_GET_THREAD_NUM()+1
      IF (id.EQ.1) CALL PRINT_MESSAGE('solo',27,'R',id)
C$OMP BARRIER
      IF (id.EQ.1) CALL SLEEP(1)
      DO i=1,2
       CALL seaice_lsr(id)
       CALL lsr(id)
      ENDDO
C$OMP END PARALLEL
      CLOSE(27)
      END
      SUBROUTINE PRINT_MESSAGE(msg,unit,sq,id)
      CHARACTER*(*) msg,sq
      INTEGER unit,id
      WRITE(unit,'(I1,A,A)') id,sq,msg
      END
FORTRAN
for mth_src in seaice_lsr lsr; do
  {
    echo "      SUBROUTINE $mth_src(myThid)"
    cat <<'FORTRAN'
      INTEGER myThid
      LOGICAL doIterate4u,doIterate4v
      doIterate4u=.TRUE.
      doIterate4v=.FALSE.
#ifndef FIXTURE
      STOP 11
#endif
#ifdef EXTRA
      IF (myThid.EQ.1) CALL PRINT_MESSAGE('solo',27,'R',myThid)
#endif
#ifndef QUIET
      IF ( doIterate4u .OR. doIterate4v ) THEN
        CALL PRINT_MESSAGE( 'warn',27,'R',myThid )
        CALL PRINT_MESSAGE( '1.25',27,'R',myThid )
      ENDIF
#endif
      END
FORTRAN
  } > "$job_exp/code/$mth_src.F"
done
commit_job mth-lsr
mth_lsr=$job_sha
job_base=mth-lsr candidate_job mth-extra code/extra yes
mth_extra=$job_sha
job_base=mth-lsr candidate_job mth-omit-rules code/omit-rules yes
mth_omit=$job_sha
job_base=mth-lsr candidate_job mth-quiet code/quiet yes
mth_quiet=$job_sha
mth_collisions=()
for suffix in mk inc; do
  job_base=mth candidate_job "mth-collision-$suffix" input/prepare_run '#!/bin/sh' \
    'ln -s "$JOB_BUILDS.untouched" ../../../../cand.'"$suffix"
  mth_collisions+=("$job_sha")
done
job_git checkout --quiet pin
fresh_job lsr
mth_expected="$job_root/lsr-lines"
{
  echo 1Rsolo
  for _ in 1 2 3 4; do printf '%s\n' 1Rwarn 2Rwarn 1R1.25 2R1.25; done
} > "$mth_expected"
expect_job "mth collective callers" 0 PASS "files=5" "ref cand" "" mth_job input "$mth_lsr" "$mth_lsr"
OMP_THREAD_LIMIT=1 OMP_DYNAMIC=TRUE expect_job "mth print fixture excludes inherited team limits" \
  0 PASS "files=5" cand "is cached" mth_job input "$mth_lsr" "$mth_lsr"
expect_accept "mth each warning, value, repeated call and thread in order" \
  diff "$mth_expected" "$job_dir/cache/$mth_lsr"/*/exp1/input/mth/STDERR.0000
expect_accept "mth cache excludes unordered builds" \
  grep -Fxq 'LSR messages: thread order' "$job_dir/cache/$mth_lsr"/*/fingerprint
expect_job "mth disabled collective diagnostics" 0 PASS "files=5" "ref cand" "" mth_job input "$mth_quiet" "$mth_quiet"
expect_exact "mth noncollective calls unaffected" 0 "==1Rsolo" cat "$job_dir/cache/$mth_quiet"/*/exp1/input/mth/STDERR.0000
for bad in "$mth_omit" "$mth_extra"; do
  expect_job "mth unverified LSR candidate $bad" 1 FAIL "LSR" cand "!compare:" mth_job input "$mth_lsr" "$bad"
  expect_job "mth unverified LSR reference $bad" 2 ERROR "LSR" ref "!compare:" mth_job input "$bad" "$mth_lsr"
  expect_accept "mth no unverified reference $bad" test ! -d "$job_dir/cache/$bad"
done
for bad in "${mth_collisions[@]}"; do
  echo untouched > "$JOB_BUILDS.untouched"
  expect_job "mth LSR rules collision $bad" 1 FAIL "cannot prepare LSR rules" ref "!compare:" \
    mth_job input "$bad" "$mth_lsr"
  expect_exact "mth no write through link $bad" 0 "==untouched" cat "$JOB_BUILDS.untouched"
done

# Give the real comparator corrupt synthetic transcripts without touching the cache.
mth_left="$job_root/lsr-expected" mth_right="$job_root/lsr-observed"
mkdir "$mth_left" "$mth_right"
for side in "$mth_left" "$mth_right"; do
  echo '%MON stable' > "$side/output.txt"
  echo state > "$side/state.data"
done
cp "$mth_expected" "$mth_left/STDERR.0000"
for change in '3{h;d;};4G' 3d 4p '2s/1R/2R/' '4s/1.25/1.26/'; do
  sed "$change" "$mth_expected" > "$mth_right/STDERR.0000" || exit 1
  expect_exact "mth rejects changed transcript $change" 1 "STDERR.0000  line" \
    uv run --offline --no-project -- python "$job_comparator" mth "$mth_left" "$mth_right"
done

# Isolate every check on the preprocessed unit, without running a malformed
# program. Use the real job and change only the compiler's output.
fresh_job "lsr with spaces"
expect_job "LSR ambiguous Make path" 2 ERROR "cannot prepare LSR rules" "" "!compare:" \
  mth_job input "$mth_pin" "$mth_pin"
fresh_job lsr-units
expect_job "LSR no solver selected" 0 PASS "files=4" "ref cand" "" mth_job input "$mth_pin" "$mth_pin"
mth_unit_job() {
  local -x JOB_LSR_UNITS="$mth_units" MAKEFILES=""
  mth_job input "$mth_pin" "$mth_pin" compare "${1:-mth}"
}
mth_reject_unit() {
  expect_job "LSR $mth_src $1" 1 FAIL "cannot verify collective LSR messages" cand "!compare:" mth_unit_job
}
for mth_src in seaice_lsr lsr; do
  mth_units="$job_root/$mth_src.units"
  mkdir "$mth_units" || exit 1
  mth_file="$mth_units/$mth_src"
  mth_sample="$job_root/$mth_src.sample"
  cat > "$mth_sample" <<UNIT
      SUBROUTINE mth_$mth_src(msg)
      CALL PRINT_MESSAGE(msg)
      END
      SUBROUTINE $mth_src
      IF ( doIterate4u .OR. doIterate4v ) THEN
       CALL mth_$mth_src('warn')
       CALL mth_$mth_src('1.25')
      ENDIF
      END
UNIT
  : > "$mth_file.F"
  mth_reject_unit "missing preprocessed file"
  cp "$mth_sample" "$mth_file.f" || exit 1
  expect_job "LSR $mth_src accepts .f" 0 PASS "files=4" cand "" mth_unit_job
  : > "$mth_file.f"
  cp "$mth_sample" "$mth_file.for" || exit 1
  expect_job "LSR $mth_src prefers .for" 0 PASS "files=4" cand "" mth_unit_job
  for edit in 'no wrapper:1d' 'duplicate wrapper:1p' 'no delegate:2d' 'duplicate delegate:2p' \
      'one call:/warn/d' 'three calls:/warn/p' 'noncollective pair:/IF (/s/doIterate4u .OR. doIterate4v/myThid.EQ.1/' \
      'one call outside the block:/1\.25/h;/1\.25/d;/ENDIF/G'; do
    sed "${edit#*:}" "$mth_sample" > "$mth_file.for" || exit 1
    mth_reject_unit "${edit%%:*}"
  done
done
# The last unit would fail the OpenMP check. Single must neither validate
# it nor supply the extra rules to make.
: > "$JOB_BUILDS.rules"
expect_job "LSR single skips validation" 0 PASS "files=4" "ref cand" "" mth_unit_job single
expect_accept "LSR single supplies no ordering rules" test ! -s "$JOB_BUILDS.rules"
