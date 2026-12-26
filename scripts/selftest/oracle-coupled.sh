# shellcheck shell=bash disable=SC2154  # sourced after the MPI fixture
# Three genmake_local files and no ordinary code/ or input/ directory.
job_git checkout --quiet pin
cpl=cpl_aim+ocn
cpl_dir="$job_source/verification/$cpl"
for part in cpl ocn atm; do
  mkdir -p "$cpl_dir"/{code_,build_,input_}"$part" "$cpl_dir/input_$part.icedyn"
  echo "$part" > "$cpl_dir/build_$part/genmake_local"
  touch "$cpl_dir/code_$part/SIZE.h"
  echo "$part" > "$cpl_dir/input_$part/shared"
  echo main > "$cpl_dir/input_$part/data"
  echo icedyn > "$cpl_dir/input_$part.icedyn/data"
  printf '#!/bin/sh\ntest -f ../../exp1/input/data && cat data shared > prepared\n' > "$cpl_dir/input_$part/prepare_run"
  chmod +x "$cpl_dir/input_$part/prepare_run"
done
printf '#!/bin/sh\ncat data shared > prepared && echo chosen >> prepared\n' > "$cpl_dir/input_ocn.icedyn/prepare_run"
chmod +x "$cpl_dir/input_ocn.icedyn/prepare_run"
cat > "$job_source/tools/genmake2" <<'STUB'
#!/bin/sh
part=$(cat genmake_local) || exit 9
[ "${PWD##*/}" = "build_$part" ] && [ "$*" = "-of=../../../tools/build_options/fixture_a -mpi" ] || exit 9
[ "$FC" = "$MPI_HOME/bin/mpif77" ] && [ -f "$NETCDF_ROOT/include/netcdf.inc" ] || exit 9
echo "configuring $part"
case "$(cat ../fault)" in
  "$part-disabled") echo 'Due to this failure, the "profiles" package is now DISABLED.' >&2 ;;
  "$part-nolog") rm genmake.out ;;
  "$part-broken") exit 0 ;; # no Makefile, make depend will fail
esac
touch Makefile
STUB
# Split the one MPI launch into its three single-process applications.
cat > "$cpl_dir/launch-coupled" <<'STUB'
echo coupled >> "$JOB_LAUNCHES"
echo launcher
echo diagnostic >&2
[ "$1" = --oversubscribe ] || exit 11
shift
for rank in 0 1 2; do
  [ "$1 $2" = "-np 1" ] || exit 12
  shift 2
  command=()
  while [ "$#" -gt 0 ] && [ "$1" != : ]; do command+=("$1"); shift; done
  [ "${#command[@]}" -gt 0 ] && OMPI_COMM_WORLD_RANK=$rank "${command[@]}" || exit 13
  if [ "$rank" -lt 2 ]; then [ "$1" = : ] && shift || exit 14; fi
done
[ "$#" -eq 0 ] && [ "$(cat fault)" != late ] || exit 19
if [ "$(cat fault)" = lost ]; then mv rank_0 other && ln -s other rank_0; fi
STUB
cat > "$cpl_dir/model-coupled" <<'STUB'
parts=(cpl ocn atm)
part=${parts[OMPI_COMM_WORLD_RANK]}
[[ "$1" = */build_"$part"/mitgcmuv ]] && cd "rank_$OMPI_COMM_WORLD_RANK" || exit 21
echo "worker $part"
echo "warning $part" >&2
fault=$(cat ../fault)
cat prepared > value.data || exit 22
if [ "$fault" = "$part-diff" ]; then echo extra >> value.data; fi
[ "$part" != cpl ] || exit 0
if [ "$fault" != "$part-silent" ]; then echo "%MON $part" > STDOUT.0000; fi
if [ "$fault" != "$part-early" ]; then echo "PROGRAM MAIN: Execution ended Normally" >> STDOUT.0000; fi
STUB
echo good > "$cpl_dir/fault"
commit_job coupled
cpl_pin=$job_sha
for fault in {cpl,ocn,atm}-{disabled,nolog,diff,broken} {ocn,atm}-{early,silent} late lost; do
  echo "$fault" > "$cpl_dir/fault"
  commit_job "cpl-$fault"
done
job_git checkout --quiet coupled
job_git rm -q "verification/$cpl/build_ocn/genmake_local"
commit_job cpl-unconfigured
job_git checkout --quiet coupled
echo 'exit 1' >> "$cpl_dir/input_atm/prepare_run"
commit_job cpl-unprepared
job_git checkout --quiet coupled
job_git rm -qr "verification/$cpl/input_atm.icedyn"
commit_job cpl-missing
cpl_missing=$job_sha
job_git checkout --quiet coupled
job_git rm -qr "verification/$cpl/input_ocn"
commit_job cpl-no-primary
cpl_no_main=$job_sha
job_git checkout --quiet pin
fresh_job coupled
cpl_job() {
  job_runmode=coupled job_input=${3:-input} submit_job "$job_dir" "$cpl" "$1" "$2" fixture_a 2 compare ""
}
cpl_failure() {
  local bad
  bad=$(job_git rev-parse "cpl-$1")
  expect_job "coupled $1 reference" 2 ERROR "reference build or run failed$2" "${3//cand/ref}" "$4" cpl_job "$bad" "$cpl_pin"
  expect_job "coupled $1 candidate" 1 FAIL "candidate build or run failed$2" "$3" "$4" cpl_job "$cpl_pin" "$bad"
}
: > "$JOB_LAUNCHES"
expect_job "coupled no primary" 2 ERROR "missing input directory input_ocn" "" "" cpl_job "$cpl_pin" "$cpl_no_main"
expect_job "coupled, no coupler end marker" 0 PASS "runmode=coupled" "ref ref ref cand cand cand" \
  "compare: 2 monitor lines and 16 files identical." cpl_job "$cpl_pin" "$cpl_pin"
expect_accept "coupled single launch per side" test "$(cat "$JOB_LAUNCHES")" = $'coupled\ncoupled'
cpl_cache=$(echo "$job_dir/cache/$cpl_pin"/*/"$cpl/input/coupled")
expect_accept "coupled MPI fingerprint" grep -Fq 'project Open MPI:' "$cpl_cache/../../../fingerprint"
expect_exact "coupled leaves MNC directory allocation alone" 1 "" grep -F 'MNC directories:' "$cpl_cache/../../../fingerprint"
expect_accept "coupled launcher stdout" grep -Fxq launcher "$cpl_cache/output.txt"
expect_accept "coupled launcher stderr" grep -Fxq diagnostic "$cpl_cache/stderr.txt"
expect_accept "coupled worker capture" grep -Fxq 'warning ocn' "$cpl_cache/mpi-streams/1/stderr.txt"
expect_job "coupled icedyn" 0 PASS "input=icedyn" "ref ref ref cand cand cand" "16 files identical" cpl_job "$cpl_pin" "$cpl_pin" icedyn
expect_job "coupled missing alternate candidate" 2 ERROR "missing input directory input_atm.icedyn" "" "" cpl_job "$cpl_pin" "$cpl_missing" icedyn
expect_job "coupled missing alternate reference" 2 ERROR "missing input directory input_atm.icedyn" "" "" cpl_job "$cpl_missing" "$cpl_pin" icedyn
cpl_parts=(cpl ocn atm)
cpl_prior=("" cand "cand cand")
for rank in 0 1 2; do
  part=${cpl_parts[rank]}
  expect_accept "coupled $part main" test "$(cat "$cpl_cache/rank_$rank/value.data")" = "main
$part"
  prepared=$part
  if [ "$part" = ocn ]; then prepared="$part"$'\nchosen'; fi
  expect_accept "coupled $part alternate and fallback" test \
    "$(cat "$job_dir/cache/$cpl_pin"/*/"$cpl/icedyn/coupled/rank_$rank/value.data")" = "icedyn
$prepared"
  cpl_failure "$part-disabled" ": $part: genmake2 disabled packages: profiles" "${cpl_prior[rank]}" profiles
  cpl_failure "$part-nolog" ": $part: cannot read genmake.out" "${cpl_prior[rank]}" "cannot read genmake.out"
  cpl_failure "$part-broken" ": $part: build failed" "${cpl_prior[rank]}" "build failed in"
  expect_job "coupled $part output compared" 1 FAIL "differs from pin" "cand cand cand" \
    "rank_$rank/value.data  file differs" cpl_job "$cpl_pin" "$(job_git rev-parse "cpl-$part-diff")"
  [ "$rank" -ne 0 ] || continue
  cpl_failure "$part-early" "" "cand cand cand" "no normal end in rank_$rank/STDOUT.0000"
  expect_job "coupled $part needs monitors" 2 ERROR "could not compare" "ref ref ref cand cand cand" \
    "rank_$rank/STDOUT.0000 has no \"%MON\"" cpl_job "$(job_git rev-parse "cpl-$part-silent")" "$cpl_pin"
done
cpl_failure late "" "cand cand cand" "coupled exit 19"
cpl_failure lost "" "cand cand cand" "invalid rank_0 directory"
cpl_failure unprepared ": atm: prepare_run failed" "cand cand cand" "prepare_run failed"
cpl_failure unconfigured ": ocn: missing or unreadable genmake_local" cand genmake_local
