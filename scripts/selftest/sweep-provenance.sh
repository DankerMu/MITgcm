# shellcheck shell=bash disable=SC2154  # sourced in the array submission fixture
sweep_interruption() {
  local -x REV="$job_pin" EXPS=exp1 ACCOUNT_IDS=811
  local -x STALE_DIR="$item_dir/jobs/exp1/input/single/$REV"
  local identity="experiment=exp1 input=input runmode=single candidate=$REV pin=$job_pin files=0"
  local completed absent timeout mpi="$item_dir/jobs/exp1/input/mpi/$REV/verdict" marker="$STALE_DIR/compare-attempt"
  completed="$(expected_pass exp1 single 4 input "$REV") job=811_0"
  timeout="=oracle: ERROR — ${identity/single/mpi} — time limit job=811_0"
  absent="=oracle: ERROR — $identity — missing verdict job=unknown
$timeout
=task: experiment=exp1 state=TIMEOUT elapsed_seconds=2400 cpus=8
=sweep: candidate=$REV experiments=1 cases=2 PASS=0 FAIL=0 ERROR=2"
  echo '811_0|TIMEOUT|2400|8' >> "$ACCOUNT_ROWS"
  expect_item "completed case in a timed task" 0 "$completed" STUB_ACTION=run ARRAY_ID=811 make -s sweep
  # Simulate loss of the last publication. The first case did finish.
  rm "$mpi" || exit 1
  expect_item "only unfinished sibling timed out" 2 "$completed
$timeout" bash "$hpc" sweep-result
  cp "$STALE_DIR/slurm.log" "$tmp/completed-log" || exit 1
  printf '#!/bin/bash\nif [ "${2-}" = compare ]; then export PATH=/nonexistent; fi\nexec "%s" "$@"\n' \
    "$(command -v python3)" > "$stub/python3" && chmod +x "$stub/python3" || exit 1
  sweep_reject "cannot launch single scheduler" "submission failed" STUB_REJECT=1 make -s compare
  rm "$stub/python3" || exit 1
  expect_item "launch failure preserves earlier result" 2 "$completed
$timeout" make -s sweep-result
  expect_item "reject completed case" 2 "submission failed (exit status 1)" STUB_REJECT=1 make -s compare
  expect_item "reject timed out case" 2 "submission failed (exit status 1)" STUB_REJECT=1 make -s compare RUNMODE=mpi
  expect_item "single rejection preserves both jobs" 2 "$completed
$timeout" make -s sweep-result
  expect_accept "single rejection preserves log" cmp "$tmp/completed-log" "$STALE_DIR/slurm.log"
  stub="$tmp/stub" expect_item "single interrupted before worker startup" 2 "no verdict recorded" \
    STUB_ACTION=skip make -s compare
  expect_item "interrupted case cannot inherit old timeout" 2 "$absent" bash "$hpc" sweep-result
  expect_item "reject interrupted single retry" 2 "submission failed" STUB_REJECT=1 make -s compare
  expect_item "single retry preserves interruption" 2 "$absent" make -s sweep-result
  expect_item "single read sees no verdict" 2 "no verdict recorded" make -s compare-result
  stub="$tmp/stub" expect_item "prepare after interruption" 0 "=oracle: $item_ref is ready" make -s oracle-ref
  expect_item "array retry rejected after interruption" 2 "submission failed" STUB_REJECT=1 bash "$hpc" sweep
  expect_item "rollback preserves single interruption" 2 "$absent" make -s sweep-result
  mkdir "$mpi" || exit 1
  sweep_reject "staging interrupted after single marker" "submission failed" bash "$hpc" sweep
  rmdir "$mpi" || exit 1
  expect_item "partial staging restores interruption" 2 "$absent" bash "$hpc" sweep-result
  expect_item "reject previous single success" 2 "submission failed" STUB_REJECT=1 REV="$job_same" make -s compare
  expect_item "other candidate keeps both jobs" 0 "$item_pass job=4711
$item_mpi job=720_0" ACCOUNT_IDS=720 REV="$job_same" make -s sweep-result
  echo '817_0|TIMEOUT|2400|8' >> "$ACCOUNT_ROWS"
  expect_item "same case timed out on another candidate" 2 \
    "=oracle: ERROR — ${identity/$REV/$candidate} — time limit job=817_0" \
    ACCOUNT_IDS=817 ARRAY_ID=817 REV="$candidate" STUB_ACTION=skip bash "$hpc" sweep
  expect_item "other candidate cannot claim interrupted case" 2 "$absent" make -s sweep-result
  echo '812_0|TIMEOUT|1800|8' >> "$ACCOUNT_ROWS"
  ACCOUNT_IDS=812
  timeout="=oracle: ERROR — $identity — time limit job=812_0
${timeout/811_0/812_0}"
  expect_item "new array takes both cases" 2 "$timeout" STUB_ACTION=skip ARRAY_ID=812 bash "$hpc" sweep
  expect_item "both timeouts belong to new array" 2 "$timeout" make -s sweep-result
  # A damaged marker must stop the submission before it can withdraw evidence.
  echo '813_0|COMPLETED|90|4' >> "$ACCOUNT_ROWS"
  ACCOUNT_IDS=813
  expect_item "completed array before marker damage" 0 "${completed/811_0/813_0}" STUB_ACTION=run ARRAY_ID=813 make -s sweep
  cp "$STALE_DIR/verdict" "$tmp/pin-completed" || exit 1
  ln -s "$tmp/no-attempt" "$marker" || exit 1
  stub="$tmp/stub" sweep_reject "linked single marker" "submission failed" STUB_ACTION=skip make -s compare
  expect_accept "linked marker untouched" test ! -e "$tmp/no-attempt"
  rm "$marker" && echo corrupt > "$marker" || exit 1
  stub="$tmp/stub" sweep_reject "invalid single marker" "submission failed" STUB_ACTION=skip make -s compare
  expect_accept "invalid marker preserved previous evidence" cmp "$tmp/pin-completed" "$STALE_DIR/verdict"
  rm "$marker" || exit 1
  expect_item "uncertain single submission" 2 "SSH connection dropped" STUB_REJECT=255 make -s compare
  expect_item "uncertain single hides old success" 2 "=oracle: ERROR — $identity — missing verdict job=unknown" make -s sweep-result
}

sweep_provenance() {
  local item_dir="$tmp/scratch/zoltan/provenance"
  local -x REV="$job_same" ACCOUNT_ROWS="$tmp/provenance-rows" ACCOUNT_IDS=923
  local -x STALE_DIR="$item_dir/jobs/exp2/input/single/$REV"
  local serial="$item_dir/jobs/exp1/input/single/$REV/verdict" sibling="$item_dir/jobs/exp1/input/mpi/$REV/verdict"
  local expected report first="experiment=exp1 input=input runmode=single candidate=$REV pin=$job_pin"
  local other="experiment=exp2 input=input runmode=single candidate=$REV pin=$job_pin"
  local totals="=sweep: candidate=$REV experiments=2 cases=3"
  local last batch_name earlier fault origin digest
  last=$(expected_pass exp2 single 4)
  printf '%s\n' '923_0|COMPLETED|20|2' '923_1|COMPLETED|10|2' > "$ACCOUNT_ROWS"
  # Even an explicit list containing every experiment is a partial request.
  expected="=scope: partial experiments=2
$item_pass job=923_0
$item_mpi job=923_0
$last job=923_1
$totals PASS=3 FAIL=0 ERROR=0"
  expect_item "explicit all is partial" 0 "$expected" STUB_ACTION=run ARRAY_ID=923 make -s sweep EXPS="exp2 exp1"
  report=${out#*923$'\n'}
  expect_item "read explicit all" 0 "$expected" make -s sweep-result EXPS="exp1 exp2"
  expect_accept "explicit scope repeats" test "$out" = "$report"
  cp "$serial" "$tmp/earlier-verdict" || exit 1
  earlier=$(cat "$job_tools/batch")

  # Array 720 timed out before its second task published any result.
  printf '%s\n' '720_0|COMPLETED|90|4' '720_1|TIMEOUT|2400|8' >> "$ACCOUNT_ROWS"
  ACCOUNT_IDS=720
  expected="=scope: full experiments=2
$item_pass job=720_0
$item_mpi job=720_0
=oracle: ERROR — $other files=0 — time limit job=720_1
$totals PASS=2 FAIL=0 ERROR=1"
  expect_item "timeout supersedes earlier success" 2 "$expected" TIMEOUT_INDEX=1 STUB_ACTION=run ARRAY_ID=720 bash "$hpc" sweep
  report=${out#*720$'\n'}
  expect_item "full timeout readback" 2 "$expected" bash "$hpc" sweep-result
  expect_accept "full timeout repeats" test "$out" = "$report"
  batch_name=$(cat "$job_tools/batch")
  batch_name=${batch_name##*/}
  echo '316_0|COMPLETED|60|2' >> "$ACCOUNT_ROWS"
  expect_item "retry timeout only" 0 "=scope: partial experiments=1
$last job=316_0
=sweep: candidate=$REV experiments=1 cases=1 PASS=1 FAIL=0 ERROR=0" \
    ACCOUNT_IDS=316 STUB_ACTION=run ARRAY_ID=316 TASK_PARENT= make -s sweep EXPS=exp2
  ACCOUNT_IDS=316,720
  expected="=scope: full experiments=2
$item_mpi job=720_0
$last job=316_0
=accounting: tasks=2 core_seconds=480 core_hours=0.133333"
  expect_item "full read after lower numbered retry" 0 "$expected
$item_pass job=720_0
$totals PASS=3 FAIL=0 ERROR=0" make -s sweep-result
  expect_item "IDs survive accounting outage" 2 "$item_pass job=720_0
$last job=316_0
=accounting: tasks=2 core_hours=unavailable" ACCOUNT_STATUS=9 bash "$hpc" sweep-result
  expect_item "rejected rerun" 2 "submission failed" STUB_REJECT=1 EXPS=exp1 bash "$hpc" sweep
  expect_item "rollback restores original provenance" 0 "$expected
$item_pass job=720_0" bash "$hpc" sweep-result
  mv "$item_dir/sweeps" "$tmp/held-sweeps" || exit 1
  expect_item "array records without any task history" 2 "=oracle: ERROR — $first files=0 — invalid verdict job=unknown
$totals PASS=0 FAIL=0 ERROR=3" bash "$hpc" sweep-result
  mv "$tmp/held-sweeps" "$item_dir/sweeps" || exit 1

  # The current verdict and origin must belong together, even if two runs
  # produced exactly the same details at the same array index.
  cp "$serial" "$tmp/current-verdict" && cp "$tmp/earlier-verdict" "$serial" || exit 1
  expect_item "stale batch cannot impersonate current task" 2 "$expected
=oracle: ERROR — $first files=0 — invalid verdict job=unknown" bash "$hpc" sweep-result
  sed -n '1,2p' "$tmp/current-verdict" > "$serial"
  expect_item "historical record never inherits an array ID" 0 "$expected
$item_pass job=unknown" make -s sweep-result
  for fault in index array token candidate revision pin malformed padded zero extra altered swapped; do
    sed -n '1,2p' "$tmp/current-verdict" > "$serial"
    case "$fault" in
      index) origin="sweep $batch_name 720_1" ;;
      array) origin="sweep $batch_name 923_0" ;;
      token) origin="sweep ${earlier##*/} 720_0" ;;
      candidate) origin="sweep ${batch_name/$REV/$job_pin} 720_0" ;;
      revision|pin)
        origin="sweep $batch_name 720_0"
        if [ "$fault" = revision ]; then
          sed -n "2s/candidate=$REV/candidate=$job_pin/;1,2p" "$tmp/current-verdict" > "$serial"
        else
          sed -n "2s/pin=$job_pin/pin=$REV/;1,2p" "$tmp/current-verdict" > "$serial"
        fi ;;
      malformed) origin="compare login7" ;;
      padded) origin="compare 0042" ;;
      zero) origin="compare 0" ;;
      extra) origin="compare 42 extra" ;;
      altered) origin="compare 42" ;;
      swapped) origin="" ;;
    esac
    if [ "$fault" = swapped ]; then
      sed -n '3p' "$sibling" >> "$serial"
    else
      digest=$({ cat "$serial"; echo "$origin"; } | shasum -a 256) || exit 1
      if [ "$fault" = altered ]; then origin="compare 43"; fi
      echo "${digest%% *} $origin" >> "$serial"
    fi
    expect_item "invalid provenance $fault" 2 "$expected
=oracle: ERROR — $first files=0 — invalid verdict job=unknown
$totals PASS=2 FAIL=0 ERROR=1" bash "$hpc" sweep-result
  done
  cp "$tmp/current-verdict" "$serial" || exit 1
  echo 923 > "$item_dir/sweeps/$batch_name/job-id"
  expect_item "wrong receipt cannot transfer an old ID" 2 "$item_pass job=unconfirmed
$item_mpi job=unconfirmed
$last job=316_0
$totals PASS=3 FAIL=0 ERROR=0" ACCOUNT_IDS=316 bash "$hpc" sweep-result
  echo 720 > "$item_dir/sweeps/$batch_name/job-id"

  # A fresh comparison can replace a single case, never its MPI sibling.
  stub="$tmp/stub" expect_item "failed single rerun" 2 "the candidate build or run failed" \
    SLURM_JOB_ID=4711 JOB_EXCH2=wrong make -s compare
  expect_item "single failure wins over array PASS" 1 "$expected
=oracle: FAIL — $first build=pure files=0 — the candidate build or run failed job=4711
$totals PASS=2 FAIL=1 ERROR=0" bash "$hpc" sweep-result
  stub="$tmp/stub" expect_item "successful single rerun" 0 "$item_pass" SLURM_JOB_ID=4711 make -s compare
  stub="$tmp/stub" expect_item "reference after single rerun" 0 "=oracle: $item_ref is ready" make -s oracle-ref
  expect_item "single success replaces only one result" 0 "$expected
$item_pass job=4711
$totals PASS=3 FAIL=0 ERROR=0" make -s sweep-result
  stub="$tmp/stub" expect_item "single comparison at pin" 0 "$(expected_pass exp1 single 4 input "$job_pin")" \
    SLURM_JOB_ID=4711 make -s compare REV="$job_pin"
  stub="$tmp/stub" expect_item "prepare over pin comparison" 0 "=oracle: $item_ref is ready" make -s oracle-ref
  expect_item "preparation preserves pin provenance" 2 "$(expected_pass exp1 single 4 input "$job_pin") job=4711
=sweep: candidate=$job_pin experiments=1 cases=2 PASS=1 FAIL=0 ERROR=1" REV="$job_pin" EXPS=exp1 bash "$hpc" sweep-result
  expect_item "array disagrees with its numeric receipt" 2 "=oracle: ERROR — ${other/$REV/$job_pin} files=0 — invalid verdict job=unknown
=sweep: candidate=$job_pin experiments=1 cases=1 PASS=0 FAIL=0 ERROR=1" STUB_ACTION=run ARRAY_ID=923 TASK_PARENT=720 \
    STALE_DIR="$item_dir/jobs/exp2/input/single/$job_pin" ACCOUNT_IDS=923 EXPS=exp2 REV="$job_pin" bash "$hpc" sweep
  sweep_interruption
  stub="$tmp/stub" expect_item "queued comparison fails" 2 "libnetcdff7 checksum" \
    SLURM_JOB_ID=4711 STUB_ACTION=libnetcdff7 make -s compare
  expect_item "compute error keeps its job" 2 "$expected
=oracle: ERROR — $first build=pure files=0 — NetCDF Fortran: libnetcdff7 checksum mismatch job=4711
$totals PASS=2 FAIL=0 ERROR=1" bash "$hpc" sweep-result
  stub="$tmp/stub" expect_item "preflight stopped before submission" 2 "libnetcdff7 checksum" \
    SLURM_JOB_ID=4711 make -s compare
  expect_item "preflight cannot claim compute job" 2 "$expected
=oracle: ERROR — $first build=pure files=0 — NetCDF Fortran: libnetcdff7 checksum mismatch job=unknown" bash "$hpc" sweep-result
}
sweep_provenance
