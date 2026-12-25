# shellcheck shell=bash disable=SC2154  # sourced in the stub command fixture
# Use its upload paths and leakage checks. Only the array scheduler is different.
sweep_reject() {
  expect_item "sweep $1" 2 "$2" "${@:3}"
  if [ -s "$item_calls" ] || [ -e escaped ]; then
    echo "FAIL  sweep: $1 submitted a job or executed an argument"
    fail=$((fail + 1))
  fi
}
sweep_submissions() {
  local item_dir="$tmp/scratch/zoltan/arrays" stub="$tmp/array-tools" candidate batch pair key number part
  local -x MPI_FIXTURE="$tmp/array-mpi"
  mkdir "$MPI_FIXTURE" && cp "$mpi_tar" "$MPI_FIXTURE/source.tar.bz2" || exit 1
  cp -R "$job_source" "$tmp/array-source" && cd "$tmp/array-source" || exit 1
  cp -R "$tmp/stub" "$stub" && rm "$stub/sbatch" || exit 1
  cat > "$stub/sbatch" <<'STUB'
#!/bin/bash
printf '%s\n' "$@" >> "$STUB_TOOLS/submissions"
while [[ "$1" == --* ]]; do shift; done
if [ "$8" = compare ]; then exit "${STUB_REJECT:?}"; fi # No receipt, worker or log.
[ "$2" -ef . ] && [ "$1" = "$3/job.sh" ] && [ "$8" = sweep ] || exit 9
echo "$3" > "$STUB_TOOLS/batch"
echo "Account proj-9 on quartz"
echo "login7" >&2
if [ -n "${WINNER-}" ]; then echo current > "$WINNER/verdict"; echo latest > "$WINNER/slurm.log"; exit 1; fi
[ -z "${STUB_REJECT-}" ] || exit "$STUB_REJECT"
if [ "${STUB_ACTION-}" = run ]; then find "$2/sweeps" -name 'pending.*' > "$STUB_TOOLS/pending"; fi
[ -n "${STUB_SILENT-}" ] || echo "Submitted batch job ${STUB_ID-${ARRAY_ID-4711}} on cluster quartz"
if [ -n "${STUB_WATCH-}" ]; then
  tries=0
  until grep -q 'batch job 4711' "$STUB_WATCH"; do
    tries=$((tries + 1))
    [ "$tries" -lt 25 ] || exit 8
    sleep 0.2
  done
fi
if [ "${STUB_ACTION-}" = run ]; then
  [ ! -e "$STALE_DIR/verdict" ] && [ ! -e "$STALE_DIR/slurm.log" ] || exit 9
  for list in "$3"/*.tsv; do
    task=${list##*/}; task=${task%.tsv}
    if [ "$task" = "${TIMEOUT_INDEX-}" ]; then exit 2; fi
    SLURM_ARRAY_TASK_ID=$task SLURM_ARRAY_JOB_ID=${TASK_PARENT-${ARRAY_ID-4711}} SLURM_JOB_ID=8123 \
      PATH="$STUB_TOOLS:$PATH" /bin/bash "$@" > "$3/$task.log" 2>&1 || exit 7
  done
elif [ -z "${STUB_ID-}${LATE_DROP-}" ] && [ "${STUB_SBATCH-0}" != 2 ] && [ "${STUB_ACTION-}" != skip ]; then
  # The large resource fixtures stand in for completed jobs. The two-task
  # fixture above writes its own records through the real job script.
  for list in "$3"/*.tsv; do
    while IFS=$'\t' read -r exp input mode; do
      directory="$2/jobs/$exp/$input/$mode/$5"
      mkdir -p "$directory" || exit 9
      identity="experiment=$exp input=$input runmode=$mode candidate=$5 pin=$4"
      if [ "${STUB_SBATCH-0}" = 1 ]; then
        printf 'FAIL\n%s files=0 — the candidate build or run failed\n' "$identity" > "$directory/verdict"
      else
        printf 'PASS\n%s files=4 — %s: candidate %s reproduces pin %s — compare: 1 monitor lines and 4 files identical.\n' \
          "$identity" "$exp" "$5" "$4" > "$directory/verdict"
      fi
    done < "$list"
  done
fi
if [ "${STUB_ACTION-}" = timed ]; then
  # A timed-out 27-case task published its first twenty records. The other task finished.
  for input in {2..8}; do rm "$2/jobs/exp1/$input/mth/$5/verdict" || exit 9; done
  for status in FAIL ERROR; do
    input=1
    [ "$status" != ERROR ] || input=2
    printf '%s\nexperiment=exp1 input=%s runmode=single candidate=%s pin=%s files=0 — stopped\n' \
      "$status" "$input" "$5" "$4" > "$2/jobs/exp1/$input/single/$5/verdict"
  done
  exit 2
fi
if [ "${STUB_ACTION-}" = no-receipt ]; then rm -f "$3/job-id"; fi
if [ "${STUB_ACTION-}" = bad-receipt ]; then echo invalid > "$3/job-id"; fi
exit "${STUB_SBATCH-0}"
STUB
  cat > "$stub/sacct" <<'STUB'
#!/bin/bash
echo "$*" >> "$STUB_TOOLS/accounting"
echo "login7 on quartz" >&2
[ "$*" = "-n -X -P --array -j ${ACCOUNT_IDS-4711} -o JobID,State,ElapsedRaw,AllocCPUS" ] || exit 90
if [ -n "${ACCOUNT_ROWS-}" ]; then
  if [ -n "${ACCOUNT_LAG-}" ] && [ ! -e "$ACCOUNT_LAG" ]; then
    touch "$ACCOUNT_LAG"; echo '517_0|RUNNING|15|1'; exit 0
  fi
  cat "$ACCOUNT_ROWS"
  exit "${ACCOUNT_STATUS-0}"
fi
echo '4711_1|COMPLETED|30|2'
echo '4711_0|COMPLETED|90|4'
printf '4711_%s|COMPLETED|0|8\n' {2..55}
STUB
  chmod +x "$stub/sbatch" "$stub/sacct" || exit 1
  for part in cpl ocn atm; do
    mkdir -p "verification/cpl_aim+ocn/input_$part"{,.icedyn}
    touch "verification/cpl_aim+ocn/input_$part"{,.icedyn}/data
  done
  for number in {1..52} t.+1; do cp -R verification/exp2 "verification/$number" || exit 1; done
  mkdir verification/t.+1/input.test && touch verification/t.+1/input.test/data
  git add -f verification && git commit -qm 'test(oracle): grow sweep scope to 56 experiments' || exit 1
  candidate=$(git rev-parse HEAD)
  git config --local mitgcm.mpiNode qn07
  sweep_reject "failed NetCDF package" "cannot prepare NetCDF" NC_FAIL=download make -s sweep
  sweep_reject "failed MPI package" "stage Open MPI" MPI_BAD_PAYLOAD=1 make -s sweep
  expect_item "sweep full" 0 "=scope: full experiments=56
experiments=56 minutes-per-task=40
=Submitted batch job 4711
=sweep: candidate=$candidate experiments=56 cases=59 PASS=59 FAIL=0 ERROR=0" MITGCM_HPC_PARTITION=compute make -s sweep
  local full_report=${out#*4711$'\n'}
  expect_exact "sweep: submitted once" 0 "==1" grep -c '^--array=' "$item_calls"
  expect_exact "sweep: full array" 0 "=--array=0-55%8
=--ntasks=1
=--time=40
=--cpus-per-task=8
=--wait
=--no-requeue
=--nodelist=qn07
=--partition=compute
=$candidate" cat "$item_calls"
  batch=$(cat "$job_tools/batch" || echo "$tmp/missing")
  expect_exact "sweep: job ID retained" 0 "==4711" cat "$batch/job-id"
  expect_exact "sweep: one list per experiment" 0 "==56" bash -c 'ls "$1"/*.tsv | wc -l | tr -d " "' _ "$batch"
  expect_exact "sweep: plus and dot in name" 0 $'=t.+1\tinput\tsingle\n=t.+1\ttest\tsingle' cat "$batch/55.tsv"
  touch sweep-result
  expect_item "full readback without submission" 0 "cases=59 PASS=59 FAIL=0 ERROR=0" make -s sweep-result
  expect_accept "all rows and totals match on readback" test "$out" = "$full_report"
  rm sweep-result

  local jobs="$item_dir/jobs" stale="$item_dir/jobs/exp2/input/single/$candidate"
  mkdir -p "$stale" "$jobs/t.+1/input/single/$candidate"
  echo PASS > "$stale/verdict" && echo previous > "$stale/slurm.log"
  echo other > "$jobs/t.+1/input/single/$candidate/verdict"
  expect_item "sweep subset" 0 "experiments=2 minutes-per-task=40
=Submitted batch job 4711" STUB_ACTION=run STALE_DIR="$stale" STUB_WATCH="$tmp/sent" \
    bash -o pipefail -c 'make -s sweep EXPS="exp2 exp1" | tee "$STUB_WATCH"'
  local subset_report=${out#*4711$'\n'}
  expect_exact "sweep: subset resources" 0 "=--array=0-1%8
=--time=40" cat "$item_calls"
  expect_accept "sweep: unique batch" bash -c '[ -d "$1" ] && [ "$1" != "$2" ]' _ "$batch" "$(cat "$job_tools/batch")"
  batch=$(cat "$job_tools/batch" || echo "$tmp/missing")
  expect_exact "sweep: grouped first task" 0 $'=exp1\tinput\tsingle\n=exp1\tinput\tmpi' cat "$batch/0.tsv"
  expect_exact "sweep: second task" 0 $'==exp2\tinput\tsingle' cat "$batch/1.tsv"
  expect_exact "sweep: unrelated verdict survives" 0 "=other
candidate=$candidate pin=$job_pin" cat "$jobs/t.+1/input/single/$candidate/verdict" "$stale/verdict"
  for pair in exp1/single exp1/mpi exp2/single; do
    expect_exact "sweep: real task $pair" 0 "=PASS
experiment=${pair%/*} input=input runmode=${pair#*/} candidate=$candidate pin=$job_pin" \
      cat "$jobs/${pair%/*}/input/${pair#*/}/$candidate/verdict"
  done
  . "$repo_root/scripts/selftest/sweep-provenance.sh" || exit 1
  . "$repo_root/scripts/selftest/sweep-accounting.sh" || exit 1
  . "$repo_root/scripts/selftest/sweep-results.sh" || exit 1

  expect_item "sweep historical commit" 0 "experiments=1 minutes-per-task=1125" \
    make -s sweep REV="$job_same" EXPS=exp2
  expect_exact "sweep: old scope and code" 0 "=--array=0-0%8
=--time=1125
=$job_same" cat "$item_calls"
  expect_accept "sweep: serial skips placement and MPI staging" bash -c \
    '[ -f "$1/job-id" ] && [ ! -f "$1/openmpi.pin" ] && ! grep -q -- --nodelist "$2"' _ "$(cat "$job_tools/batch")" "$item_calls"
  expect_item "sweep valid punctuation" 0 "experiments=1 minutes-per-task=107" \
    MITGCM_HPC_CPUS=3 make -s sweep EXPS=t.+1
  expect_exact "sweep: literal dot and plus" 0 $'=t.+1\tinput\tsingle\n=t.+1\ttest\tsingle' cat "$(cat "$job_tools/batch")/0.tsv"
  expect_exact "sweep: cores and floor" 0 "=--cpus-per-task=3
=--time=107" cat "$item_calls"

  expect_item "sweep coupled only" 0 "=Submitted batch job 4711" make -s sweep EXPS=cpl_aim+ocn
  batch=$(cat "$job_tools/batch" || echo "$tmp/missing")
  expect_exact "sweep: coupled uses MPI" 0 "=--nodelist=qn07
=cpl_aim+ocn	icedyn	coupled
=$mpi_version $mpi_digest" cat "$item_calls" "$batch/0.tsv" "$batch/openmpi.pin"

  local bad
  for bad in '' ' ' 'exp1 exp1' 'exp1 unknown' '--all' 'exp1;touch escaped' \
      '$(shell touch escaped)' '$(touch escaped)'; do
    sweep_reject "bad EXPS" "invalid sweep scope" make -s sweep EXPS="$bad"
  done
  sweep_reject "invalid revision" "invalid sweep scope" make -s sweep REV='$(shell touch escaped)'
  sweep_reject "extra arguments" "sweep takes EXPS" bash "$hpc" sweep exp1
  sweep_reject "single input" "sweep takes EXPS" make -s sweep EXP=exp1
  for bad in 0 08 '2;touch escaped' 65534; do
    sweep_reject "bad CPU count" "invalid sweep scope" MITGCM_HPC_CPUS="$bad" bash "$hpc" sweep
  done
  sweep_reject "invalid partition" "invalid sweep settings" MITGCM_HPC_PARTITION='x;touch escaped' make -s sweep
  sweep_reject "bad options" "invalid optfile" MITGCM_HPC_OPTFILE="x'" make -s sweep

  cp constraints.yaml "$tmp/array-config"
  rewrite_constraint '^      max_parallel_jobs: .*$' '      max_parallel_jobs: 3'
  rewrite_constraint '^      max_core_hours: .*$' '      max_core_hours: 8'
  expect_item "sweep one minute" 0 "experiments=56 minutes-per-task=1" make -s sweep
  expect_exact "sweep: configured limits" 0 "=--array=0-55%3
=--time=1" cat "$item_calls"
  rewrite_constraint '^      max_core_hours: .*$' '      max_core_hours: 7'
  sweep_reject "less than one minute" "each task needs at least one minute" EXPS=exp1 bash "$hpc" sweep
  for key in max_parallel_jobs max_core_hours; do
    sed "/^      $key:/d" "$tmp/array-config" > constraints.yaml
    sweep_reject "missing $key" "cannot read $key" make -s sweep
    for bad in 0 -1 1.5 429496729600; do
      sed "s/^      $key:.*/      $key: $bad/" "$tmp/array-config" > constraints.yaml
      sweep_reject "invalid $key $bad" "invalid sweep scope" make -s sweep
    done
  done
  cp "$tmp/array-config" constraints.yaml

  sweep_reject "batch directory failure" "cannot create sweep batch" STUB_DROP='*mktemp -d*' make -s sweep
  sweep_reject "job upload" "cannot upload job.sh" STUB_DROP='*cat > *job.sh*' make -s sweep
  sweep_reject "comparator upload" "cannot upload compare-runs.py" STUB_DROP='*cat > *compare-runs.py*' make -s sweep
  sweep_reject "bad upload" "cannot upload sweep.py" STUB_DROP='*cat > *sweep.py*' make -s sweep
  sweep_reject "NetCDF preflight" "cannot prepare NetCDF" STUB_DROP='*netcdf-fortran.pin*' make -s sweep
  sweep_reject "MPI upload" "cannot upload Open MPI" STUB_DROP='*openmpi.pin*' make -s sweep
  sweep_reject "lost connection" "SSH connection dropped" STUB_DROP='* submit *' make -s sweep
  local prior="$tmp/prior" other="$jobs/exp2/input/single/$job_pin" ready="$item_dir/references/exp2/input/single/$job_pin"
  mkdir -p "$other" "$ready" && echo ready > "$ready/preparation" || exit 1
  mkdir "$prior" && printf 'PASS\nprevious\n' > "$prior/verdict" && printf 'prior log\000end' > "$prior/slurm.log"
  cp "$prior"/* "$stale" && cp "$prior"/* "$other" || exit 1
  expect_item "sweep rejected" 2 "submission failed" STUB_REJECT=1 bash "$hpc" sweep
  expect_accept "sweep: rejected rerun restores both files" diff -r "$prior" "$stale"
  rm -f "$stale/slurm.log" && mkdir "$stale/slurm.log" || exit 1
  sweep_reject "partial staging" "submission failed" make -s sweep
  expect_accept "sweep: partial staging restores verdict" cmp "$prior/verdict" "$stale/verdict"
  expect_accept "sweep: invalid log left intact" rmdir "$stale/slurm.log"
  cp "$prior"/* "$stale" || exit 1
  expect_item "sweep concurrent publication" 2 "submission failed" WINNER="$stale" make -s sweep
  expect_exact "sweep: keep newer records" 0 "=current
=latest" cat "$stale/verdict" "$stale/slurm.log"
  cp "$prior"/* "$stale" || exit 1
  expect_item "sweep uncertain loss" 2 "submission failed" STUB_REJECT=255 EXPS=exp2 bash "$hpc" sweep
  expect_exact "sweep: uncertain loss hides stale files" 0 "==" ls -A "$stale"
  expect_accept "sweep: uncertain verdict retained" cmp "$prior/verdict" "$(cat "$job_tools/batch")/0.verdict"
  expect_accept "sweep: uncertain log retained" cmp "$prior/slurm.log" "$(cat "$job_tools/batch")/0.slurm.log"
  cp "$prior"/* "$stale" || exit 1
  expect_item "sweep no ID" 2 "submission failed" STUB_REJECT=0 bash "$hpc" sweep
  expect_exact "sweep: unknown submission hides stale files" 0 "==" ls -A "$stale"
  cp "$prior"/* "$stale" || exit 1
  expect_item "sweep malformed receipt" 2 "submission failed" STUB_ID=42x STUB_SBATCH=1 bash "$hpc" sweep
  expect_exact "sweep: malformed receipt hides stale files" 0 "==" ls -A "$stale"
  cp "$prior"/* "$stale" || exit 1
  expect_item "sweep task failure" 1 "=Submitted batch job 4711
=sweep: candidate=$candidate experiments=1 cases=1 PASS=0 FAIL=1 ERROR=0" STUB_SBATCH=1 EXPS=exp2 bash "$hpc" sweep
  local failed_report=${out#*4711$'\n'}
  expect_item "failed submission result" 1 "the candidate build or run failed" EXPS=exp2 bash "$hpc" sweep-result
  expect_accept "failed submission summary repeats" test "$out" = "$failed_report"
  expect_exact "sweep: accepted failure replaces stale files" 0 "==verdict" ls -A "$stale"
  expect_exact "sweep: current verdict replaces old PASS" 0 "=FAIL" head -1 "$stale/verdict"
  expect_accept "sweep: accepted verdict retained" cmp "$prior/verdict" "$(cat "$job_tools/batch")/0.verdict"
  expect_accept "sweep: accepted log retained" cmp "$prior/slurm.log" "$(cat "$job_tools/batch")/0.slurm.log"
  expect_item "sweep task error" 2 "=Submitted batch job 4711
=sweep: candidate=$candidate experiments=56 cases=59 PASS=0 FAIL=0 ERROR=59" STUB_SBATCH=2 bash "$hpc" sweep
  failed_report=${out#*4711$'\n'}
  expect_item "unavailable results" 2 "missing verdict" bash "$hpc" sweep-result
  expect_accept "unavailable summary repeats" test "$out" = "$failed_report"
  expect_accept "sweep: other candidate unaffected" diff -r "$prior" "$other"
  expect_exact "sweep: readiness unaffected" 0 "==ready" cat "$ready/preparation"
  # Damage only the bytes arriving on the login node, preserving the digest.
  cat > "$stub/python3" <<'STUB'
#!/bin/bash
if [ "${2-}" = prepare ] && [ "${1##*/}" = netcdf-fortran.py ] && [ -n "${BAD_INSTALL-}" ]; then
  echo login7
  exit 0
elif [ "${2-}" = submit ]; then
  echo "login7 on quartz"
  if [ -n "${NO_LAUNCH-}" ]; then PATH=/nonexistent exec "$SUBMIT_PYTHON" "$@"; fi
  if [ -n "${LATE_DROP-}" ]; then "$SUBMIT_PYTHON" "$@"; exit 255; fi
  sed 's/exp1/exp3/g' | "$SUBMIT_PYTHON" "$@"
else
  exec "$SUBMIT_PYTHON" "$@"
fi
STUB
  chmod +x "$stub/python3" || exit 1
  sweep_reject "invalid installer receipt" "cannot prepare NetCDF" \
    SUBMIT_PYTHON="$(command -v python3)" BAD_INSTALL=1 make -s sweep
  cp "$prior"/* "$stale" || exit 1
  sweep_reject "cannot start scheduler" "submission failed" NO_LAUNCH=1 SUBMIT_PYTHON="$(command -v python3)" make -s sweep
  expect_accept "sweep: launch error restores both files" diff -r "$prior" "$stale"
  expect_item "sweep interrupted after acceptance" 2 "=Submitted batch job 4711
SSH connection dropped" SUBMIT_PYTHON="$(command -v python3)" LATE_DROP=1 make -s sweep
  expect_exact "sweep: accepted disconnect hides stale files" 0 "==" ls -A "$stale"
  sweep_reject "altered manifest" "submission failed" SUBMIT_PYTHON="$(command -v python3)" make -s sweep
  rm "$stub/python3" || exit 1
  mkdir -p "$tmp/not-jobs/input/single/$candidate"
  echo keep > "$tmp/not-jobs/input/single/$candidate/verdict"
  if [ -d "$jobs/51" ]; then mv "$jobs/51" "$tmp/original-51" || exit 1; fi
  ln -s "$tmp/not-jobs" "$jobs/51" || exit 1
  sweep_reject "linked result" "submission failed" make -s sweep
  if [ "$(cat "$tmp/not-jobs/input/single/$candidate/verdict")" != keep ]; then
    echo "FAIL  sweep: removed another directory's verdict"
    fail=$((fail + 1))
  fi
  cd "$job_source" || exit 1
}
sweep_submissions
