# shellcheck shell=bash disable=SC2154  # shared oracle fixture
# Exercise the task as Slurm does, using a real grouped list and the same
# comparison tools as an individual job.
job_git checkout --quiet pin
touch "$job_exp/code/inspect-threads"
for task_input in input input.{1..8}; do
  mkdir -p "$job_exp/$task_input"
  echo "$task_input" > "$job_exp/$task_input/data"
  echo ordinary > "$job_exp/$task_input/eedata"
  echo mpi > "$job_exp/$task_input/data.exch2.mpi"
  printf ' nTx=2,\n nTy=1,\n' > "$job_exp/$task_input/eedata.mth"
done
cat > "$job_exp/input/prepare_run" <<'SH'
#!/bin/sh
[ ! -e "$STALE" ] || exit 21
cat data >> "$JOB_BUILDS.order" || exit 1
if [ ! -f ../build/mpi-build ]; then
  [ -z "${MPI_HOME-}" ] || exit 22
fi
SH
chmod +x "$job_exp/input/prepare_run"
echo initial > "$job_exp/input.1/shared"
cat > "$job_exp/input.2/prepare_run" <<'SH'
#!/bin/sh
set -e
ln -s ../input.1/shared sibling
ln -s ../../exp2/input/data external
test ! -e ../../exp2/input/added
test ! -L ../input.alias
cat sibling external > linked.data
../input/prepare_run
SH
chmod +x "$job_exp/input.2/prepare_run"
commit_job task
task_pin=$job_sha
job_base=task candidate_job task-write input.1/prepare_run '#!/bin/sh' \
  'echo tainted > shared; rm ../../exp2/input/data; touch ../../exp2/input/added' \
  'ln -s input.1 ../input.alias; exit 1'
task_write=$job_sha
job_base=task candidate_job task-link input.1/prepare_run '#!/bin/sh' 'ln -s "${JOB_MODEL%/*}/safe" ../../external; exit 1'
task_link=$job_sha
job_base=task candidate_job task-diff input/data changed
task_diff=$job_sha
job_base=task candidate_job task-alt input.1/data changed
task_alt=$job_sha
job_base=task candidate_job task-error input/prepare_run '#!/bin/sh' \
  'if [ "${PWD##*/}" = run ]; then echo damaged > data.exch2; exit 1; fi'
task_error=$job_sha
job_base=task candidate_job task-broken code/broken.F invalid
task_broken=$job_sha
job_base=task candidate_job task-disabled code/genmake-case stdout
task_disabled=$job_sha
job_git checkout --quiet coupled
echo 'exit 1' >> "$cpl_dir/input_ocn/prepare_run" # icedyn has its own
commit_job task-coupled
task_coupled=$job_sha
job_git checkout --quiet pin
. "$repo_root/scripts/selftest/oracle-hybrid.sh" || exit 1
fresh_job task
job_runmode=mpi prepare_job "$job_dir" exp1 "$task_pin" "$task_pin" || exit 1
task_batch="$job_dir/batch"
mv "$job_out" "$task_batch" || exit 1
task_list=$task_batch/3.tsv
task_jobs="$job_dir/jobs"
task_run() {
  : > "$JOB_BUILDS"
  : > "$JOB_BUILDS.threads"
  : > "$JOB_BUILDS.order"
  : > "$JOB_OPTIONS"
  (cd "$job_dir" && unset MPI_HOME OMP_NUM_THREADS OMP_STACKSIZE &&
    env SLURM_ARRAY_TASK_ID="${3-3}" PATH="$job_tools:$PATH" \
      /bin/bash "$fx/scripts/oracle/job.sh" "$job_dir" "$task_batch" "$1" "$2" fixture_a 2 sweep "")
}

# Check every record and its own log, including cases after an error.
task_rows() {
  local exp input mode folder status detail rows="" data
  while IFS=$'\t' read -r exp input mode; do
    folder="$task_jobs/$exp/$input/$mode/$2"
    { read -r status && read -r detail; } < "$folder/verdict" || return 1
    [[ $detail = "experiment=$exp input=$input runmode=$mode candidate=$2 pin=$1 build=${task_kind:-pure} files="* ]] || return 1
    grep -Fxq "oracle: $status — $detail" "$folder/slurm.log" || return 1
    if [ "$exp" = exp1 ] && [ "$status" = PASS ]; then
      data=input
      if [ "$input" != input ]; then data="input.$input"; fi
      [ "$(cat "$job_dir/cache/$1"/*/"$exp/$input/$mode/Eta.0000000010.data")" = "$data" ] || return 1
    fi
    rows="$rows $status"
  done < "$task_list"
  echo "${rows# }"
}
task_builds() {
  # A disabled package must stop after genmake2, before either make step.
  if [ -z "$1" ] && [ ! -s "$JOB_OPTIONS" ]; then return 1; fi
  [ "$(paste -sd ' ' "$JOB_BUILDS")" = "$1" ]
}
task_expect() {
  local label=$1
  expect_exact "task: $label" "$2" "oracle: sweep" task_run "$3" "$4"
  expect_exact "task: $label records" 0 "==$5" task_rows "$3" "$4"
  expect_accept "task: $label builds" task_builds "$6"
  expect_exact "task: $label cleanup" 0 "==" find "$job_dir/src" -mindepth 1
}

# A malformed list must fail before the first row can invalidate a result.
task_first="$task_jobs/exp1/input/single/$task_pin/verdict"
mkdir -p "${task_first%/*}"
echo previous > "$task_first"
printf '%s\n' unchanged > "${task_first%/*}/slurm.log"
task_untouched() {
  task_run "$task_pin" "$task_pin" "$1"
  local result=$?
  [ "$(cat "$task_first")" = previous ] && [ "$(cat "${task_first%/*}/slurm.log")" = unchanged ] || return 1
  return "$result"
}
task_reject() {
  expect_exact "task: $1" 2 "invalid sweep task" task_untouched "${2-3}"
}
task_reject "missing list"
: > "$task_list"
task_reject "empty list"
task_line=$'exp1\tinput\tsingle\n'
# The trailing ! must not be discarded as though it were a newline.
for task_bad in 'exp1\tA\tsingle' 'exp1\tA\tsingle!' 'exp1\t\tsingle\n' 'exp1\tA\tmpi\textra\n' 'exp2\tA\tmpi\n' \
    'exp1\t.\tmpi\n' 'exp1\t..\tmpi\n' 'exp1\t格\tmpi\n' 'exp1\tA/B\tmpi\n' 'exp1\tA\0B\tmpi\n' 'exp1\tA\tinvalid\n' \
    'exp1\tinput\tsingle\n' 'exp1\tA\tmpi\nexp1\tB\tsingle\n'; do
  printf '%s%b' "$task_line" "$task_bad" > "$task_list"
  task_reject "invalid row $task_bad"
done
printf '%s' "$task_line" > "$task_list"
task_reject "absent index" ""
task_reject "invalid index" ../batch/3
task_reject "negative index" -1
ln -s "$task_batch" "$job_dir/batch-link" || exit 1
task_batch="$job_dir/batch-link" task_reject "batch symlink"
task_batch="batch" task_reject "relative batch"
mkdir "$job_root/outside-task" && cp "$task_list" "$job_root/outside-task/3.tsv" || exit 1
task_batch="$job_root/outside-task" task_reject "batch outside work directory"
expect_exact "task: invalid candidate" 2 "invalid sweep task" task_run "$task_pin" ../escape
expect_exact "task: unresolved candidate" 2 "invalid sweep task" task_run "$task_pin" not-a-commit
expect_exact "task: invalid pin" 2 "invalid sweep task" task_run . "$task_pin"
ln -s 3.tsv "$task_batch/4.tsv" || exit 1
task_reject "list symlink" 4
mkdir "$task_jobs/exp1/other" && ln -s "$task_jobs/exp1/other" "$task_jobs/exp1/link" || exit 1
printf 'exp1\tlink\tsingle\n' > "$task_list"
task_reject "record symlink"

# Nine inputs, three modes. A prior PASS on the last item must be gone when
# the very first prepare_run starts. Running the pin as candidate still builds it.
for task_mode in single mpi mth; do
  for task_input in input {1..8}; do printf 'exp1\t%s\t%s\n' "$task_input" "$task_mode"; done
done > "$task_list"
task_stale="$task_jobs/exp1/8/mth/$task_pin/verdict"
mkdir -p "${task_stale%/*}"
echo PASS > "$task_stale"
task_nine="PASS PASS PASS PASS PASS PASS PASS PASS PASS"
STALE="$task_stale" task_expect cold 0 "$task_pin" "$task_pin" "$task_nine $task_nine $task_nine" "ref cand ref cand ref cand"
expect_accept "task: all launches including six MPI ranks" test "$(wc -l < "$JOB_BUILDS.threads")" -eq 144
expect_accept "task: OpenMP after MPI" test "$(grep -c '^2 400M ' "$JOB_BUILDS.threads")" = 18
expect_accept "task: two builds of each mode" test "$(grep -c ' -mpi' "$JOB_OPTIONS") $(grep -c ' -omp' "$JOB_OPTIONS")" = "2 2"

printf 'exp1\t%s\tsingle\n' input 1 2 > "$task_list"
task_expect repeated 0 "$task_pin" "$task_pin" "PASS PASS PASS" cand
expect_accept "task: all three warm candidates run" test "$(wc -l < "$JOB_BUILDS.threads")" -eq 3
rm -rf "$job_dir/cache/$task_pin"/*/exp1/1/single
task_expect partial 1 "$task_pin" "$task_diff" "FAIL PASS PASS" "cand ref"
expect_accept "task: only one reference missing" test "$(wc -l < "$JOB_BUILDS.threads")" -eq 4
expect_accept "task: run each input in order" test "$(paste -sd ' ' "$JOB_BUILDS.order")" = "changed input.1 input.1 input.2"
expect_accept "task: first failure preserved" grep -Fq "differs from pin" "$task_jobs/exp1/input/single/$task_diff/verdict"
task_expect "first reference fails" 2 "$task_error" "$task_alt" "ERROR FAIL PASS" "ref cand"
task_expect "bad candidate build" 1 "$task_pin" "$task_broken" "FAIL FAIL FAIL" cand
task_expect "bad reference build" 2 "$task_broken" "$task_pin" "ERROR ERROR ERROR" ref
task_expect "disabled package" 1 "$task_pin" "$task_disabled" "FAIL FAIL FAIL" ""
expect_accept "task: checked shared genmake log once" test "$(wc -l < "$JOB_OPTIONS")" -eq 1
expect_accept "task: shared failure reason" grep -Fq 'disabled packages: mnc' "$task_jobs/exp1/2/single/$task_disabled/verdict"
printf 'exp1\t1\tmpi\nexp1\t2\tmth\n' > "$task_list"
cp "$task_batch/openmpi.pin" "$task_batch/saved"
echo invalid > "$task_batch/openmpi.pin"
task_expect "failed MPI does not poison next mode" 2 "$task_pin" "$task_pin" "ERROR PASS" cand
mv "$task_batch/saved" "$task_batch/openmpi.pin" || exit 1
printf '%s\t%s\tcoupled\n' "$cpl" input "$cpl" icedyn > "$task_list"
task_expect "coupled" 0 "$cpl_pin" "$cpl_pin" "PASS PASS" "ref ref ref cand cand cand"
task_expect "coupled preparation fails" 1 "$cpl_pin" "$task_coupled" "FAIL PASS" "cand cand cand"
printf 'exp1\t1\tsingle\n' > "$task_batch/0.tsv"
expect_exact "task: zero-based selection" 0 "=oracle: sweep exp1/1/single" task_run "$task_pin" "$task_pin" 0
expect_accept "task: unselected entries untouched" grep -Fq "pin=$task_broken" "$task_first"

# A failed input can change files that another preparation links by relative path.
printf 'exp1\t%s\tsingle\n' 1 2 > "$task_list"
task_expect "cold sibling inputs" 2 "$task_write" "$task_pin" "ERROR PASS" "ref cand"
expect_exact "task: pristine dependent cache" 0 "=initial
=1.25" cat "$job_dir/cache/$task_write"/*/exp1/2/single/linked.data
rm -rf "$job_dir/cache/$task_pin"/*/exp1/2/single
task_expect "partial sibling inputs" 1 "$task_pin" "$task_write" "FAIL PASS" "cand ref"
mkdir -p "$job_root/safe/input" && touch "$job_root/safe/input/untouched" || exit 1
task_expect "reject replaced input parent" 2 "$task_link" "$task_pin" "ERROR ERROR" ref
expect_accept "task: never clean through a linked parent" test -f "$job_root/safe/input/untouched"

printf 'exp1\t%s\tmth\n' input Patch > "$task_list"
task_expect "LSR builds reused across thread counts" 0 "$mth_lsr" "$mth_lsr" "PASS PASS" "ref cand"
expect_accept "task: LSR two threads" diff "$mth_expected" "$job_dir/cache/$mth_lsr"/*/exp1/input/mth/STDERR.0000
{
  echo 1Rsolo
  for _ in 1 2 3 4; do printf '%s\n' 1Rwarn 2Rwarn 3Rwarn 1R1.25 2R1.25 3R1.25; done
} > "$job_root/lsr-three"
expect_accept "task: LSR three threads" diff "$job_root/lsr-three" "$job_dir/cache/$mth_lsr"/*/exp1/Patch/mth/STDERR.0000

printf 'exp1\t%s\t%s\n' input single 1 single input mth > "$task_list"
hybrid_task=$(job_git rev-parse hybrid-task)
task_kind=hybrid task_expect "hybrid per mode" 0 "$hybrid_task" "$hybrid_task" "PASS PASS PASS" "ref cand ref cand"
HYBRID_FAULT=failed task_kind=hybrid task_expect "hybrid failure reused" 1 "$hybrid_task" "$hybrid_task" "FAIL FAIL FAIL" "cand cand"
expect_accept "task: hybrid error preserved" grep -Fq 'recipe failed' "$task_jobs/exp1/1/single/$hybrid_task/verdict"
. "$repo_root/scripts/selftest/oracle-mnc.sh" || exit 1
. "$repo_root/scripts/selftest/oracle-regions.sh" || exit 1
. "$repo_root/scripts/selftest/oracle-nlfs.sh" || exit 1
