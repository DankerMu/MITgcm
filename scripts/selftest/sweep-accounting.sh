# shellcheck shell=bash disable=SC2154  # sourced from the array submission fixture
sweep_accounting() {
  local -x ACCOUNT_ROWS="$tmp/allocations" ACCOUNT_IDS=517 EXPS="exp1 exp2"
  local rev totals receipt report i expected bad failed history prior n=0
  # The same experiment names already have array records for another candidate.
  mkdir verification/exp1/input.{1..8} && touch verification/exp1/input{,.1,.2,.3,.4,.5,.6,.7,.8}/eedata.mth || exit 1
  git add -f verification && git commit -qm 'test(oracle): nine inputs under all three modes' || exit 1
  rev=$(git rev-parse HEAD)
  totals="sweep: candidate=$rev experiments=2 cases=28"
  history="$item_dir/sweeps/$rev.tasks"
  # No array has been submitted for this commit, even though the same pair
  # was submitted on its parent. No scheduler query is justified.
  : > "$job_tools/accounting"
  expect_item "no array allocation on this commit" 2 "=$totals PASS=0 FAIL=0 ERROR=28" bash "$hpc" sweep-result
  local serial="$jobs/exp2/input/single/$rev"
  mkdir -p "$serial" || exit 1
  printf 'PASS\nexperiment=exp2 input=input runmode=single candidate=%s pin=%s files=4 — exp2: candidate %s reproduces pin %s — compare: 1 monitor lines and 4 files identical.\n' \
    "$rev" "$job_pin" "$rev" "$job_pin" > "$serial/verdict"
  expect_item "plain comparison still counts" 0 "cases=1 PASS=1 FAIL=0 ERROR=0" EXPS=exp2 make -s sweep-result
  expect_accept "no fabricated core hours" test "${out#*core_hours=}" = "$out"
  expect_accept "no accounting for single-case history" test ! -s "$job_tools/accounting"
  # The job script can publish a genuine PASS even if the receipt is unreadable.
  local -x STALE_DIR="$serial"
  local marker uncertain="job=unconfirmed
=task: experiment=exp2 accounting unavailable
=accounting: tasks=1 core_hours=unavailable
=sweep: candidate=$rev experiments=1 cases=1 PASS=1 FAIL=0 ERROR=0"
  expect_item "damaged first receipt" 2 "submission failed" EXPS=exp2 STUB_ACTION=run STUB_ID=42x bash "$hpc" sweep
  marker=$(cat "$job_tools/pending")
  expect_accept "pending before task execution" test -f "$marker"
  expect_item "first receipt unknown" 2 "$uncertain" EXPS=exp2 bash "$hpc" sweep-result
  expect_item "rejected retry" 2 "submission failed" EXPS=exp2 STUB_REJECT=1 bash "$hpc" sweep
  expect_item "retry preserves uncertainty" 2 "$uncertain" EXPS=exp2 bash "$hpc" sweep-result
  expect_accept "unknown first job has no query" test ! -s "$job_tools/accounting"
  if [ -f "$marker" ]; then
    mv "$marker" "$tmp/pending" && ln -s "$tmp/pending" "$marker" || exit 1
    sweep_reject "linked pending record" "submission failed" EXPS=exp2 bash "$hpc" sweep
    expect_accept "linked record untouched" test -L "$marker"
    rm "$marker" && mv "$tmp/pending" "$marker" || exit 1
  fi
  # Reverse task order. Job steps, the parent and similar IDs cannot earn time.
  cat > "$ACCOUNT_ROWS" <<'ROWS'
517_1|COMPLETED|90|4
517_10|TIMEOUT|700|9
517_0.batch|COMPLETED|800|2
517|TIMEOUT|440|3
1517_0|COMPLETED|110|1
517_0|TIMEOUT|2400|8
517_0.extern|COMPLETED|110|4
ROWS
  expected="=task: experiment=exp1 state=TIMEOUT elapsed_seconds=2400 cpus=8
=task: experiment=exp2 state=COMPLETED elapsed_seconds=90 cpus=4
=accounting: tasks=2 core_seconds=19560 core_hours=5.433333
=$totals PASS=19 FAIL=1 ERROR=8"
  expect_item "accounting with delayed task data" 2 "$expected" ARRAY_ID=517 STUB_ACTION=timed \
    ACCOUNT_LAG="$tmp/lag" bash "$hpc" sweep
  report=${out#*517$'\n'}
  receipt=$(cat "$job_tools/batch")
  expect_accept "accounting retries late data" test "$(wc -l < "$job_tools/accounting")" -eq 2
  for i in {2..8}; do
    expected="$expected
=oracle: ERROR — experiment=exp1 input=$i runmode=mth candidate=$rev pin=$job_pin files=0 — time limit job=517_0"
  done
  expected="$expected
=oracle: FAIL — experiment=exp1 input=1 runmode=single candidate=$rev pin=$job_pin files=0 — stopped job=unknown
=oracle: ERROR — experiment=exp1 input=2 runmode=single candidate=$rev pin=$job_pin files=0 — stopped job=unknown"
  expect_accept "accepted task mapping saved" cp "$history" "$tmp/accepted"
  expect_item "time limit applies only to missing records" 2 "$expected" bash "$hpc" sweep-result
  expect_accept "timeout report repeats verbatim" test "$report" = "$out"
  expect_accept "readback leaves history intact" cmp "$history" "$tmp/accepted"
  rm "$jobs/exp2/input/single/$rev/verdict" || exit 1
  expect_item "other task has a separate reason" 2 \
    "=oracle: ERROR — experiment=exp2 input=input runmode=single candidate=$rev pin=$job_pin files=0 — missing verdict job=unknown
=$totals PASS=18 FAIL=1 ERROR=9" bash "$hpc" sweep-result
  echo broken > "$jobs/exp1/2/mth/$rev/verdict"
  expect_item "timeout cannot hide damaged records" 2 \
    "=oracle: ERROR — experiment=exp1 input=2 runmode=mth candidate=$rev pin=$job_pin files=0 — invalid verdict job=unknown" \
    bash "$hpc" sweep-result

  # Resubmit one experiment as task zero under a lower job ID. Only the two
  # relevant allocations count, even when the old one also appears.
  echo '415_0|CANCELLED by 42|0|2' >> "$ACCOUNT_ROWS"
  expected="=task: experiment=exp2 state=CANCELLED elapsed_seconds=0 cpus=2
=accounting: tasks=1 core_seconds=0 core_hours=0.000000"
  expect_item "zero elapsed time" 2 "$expected" EXPS=exp2 ARRAY_ID=415 ACCOUNT_IDS=415 STUB_ACTION=skip bash "$hpc" sweep
  expect_accept "cancellation details suppressed" test "${out#*by 42}" = "$out"
  expect_item "no attribution to an older array" 2 \
    "=accounting: tasks=2 core_seconds=19200 core_hours=5.333333
=task: experiment=exp2 state=CANCELLED elapsed_seconds=0 cpus=2" ACCOUNT_IDS=415,517 bash "$hpc" sweep-result

  expect_item "no receipt" 2 "submission failed" EXPS=exp2 STUB_ACTION=run STUB_SILENT=1 STUB_SBATCH=1 bash "$hpc" sweep
  expect_item "published verdict rules out rejection" 2 "$uncertain" EXPS=exp2 ACCOUNT_IDS=415 bash "$hpc" sweep-result
  echo '416_0|TIMEOUT|90|4' >> "$ACCOUNT_ROWS"
  expect_item "prior time limit" 2 "time limit" EXPS=exp2 ARRAY_ID=416 ACCOUNT_IDS=416 STUB_ACTION=skip bash "$hpc" sweep
  expect_item "damaged rerun receipt" 2 "submission failed" EXPS=exp2 STUB_ACTION=run STUB_ID=42x STUB_SBATCH=1 bash "$hpc" sweep
  : > "$job_tools/accounting"
  expect_item "unknown rerun excludes old job" 2 "$uncertain" EXPS=exp2 ACCOUNT_IDS=416 bash "$hpc" sweep-result
  rm "$serial/verdict" || exit 1
  expect_item "unknown rerun cannot inherit timeout" 2 "missing verdict" EXPS=exp2 ACCOUNT_IDS=416 bash "$hpc" sweep-result
  expect_accept "unknown rerun skips stale job ID" test ! -s "$job_tools/accounting"
  expect_item "pending leaves sibling intact" 2 "=task: experiment=exp1 state=TIMEOUT elapsed_seconds=2400 cpus=8
=task: experiment=exp2 accounting unavailable" bash "$hpc" sweep-result
  expect_item "pending leaves other candidate intact" 0 "core_seconds=420" \
    REV="$candidate" ACCOUNT_IDS=4711 ACCOUNT_ROWS= bash "$hpc" sweep-result

  # Change the order of the IDs once more and create a fully valid result set.
  ACCOUNT_IDS=715
  printf '%s\n' '715_0|COMPLETED|30|6' '715_1|COMPLETED|45|4' > "$ACCOUNT_ROWS"
  expected="=task: experiment=exp1 state=COMPLETED elapsed_seconds=30 cpus=6
=task: experiment=exp2 state=COMPLETED elapsed_seconds=45 cpus=4
=accounting: tasks=2 core_seconds=360 core_hours=0.100000
=$totals PASS=28 FAIL=0 ERROR=0"
  expect_item "complete accounting" 0 "$expected" ARRAY_ID=715 make -s sweep
  report=${out#*715$'\n'}
  prior=$(cat "$job_tools/batch")
  expect_item "rejected array has no allocation" 2 "submission failed" STUB_REJECT=1 ARRAY_ID=717 bash "$hpc" sweep
  expect_item "rejection preserves latest accepted accounting" 0 "$expected" make -s sweep-result
  expect_accept "complete accounting repeats" test "$out" = "$report"
  mkdir "$serial/slurm.log" || exit 1
  sweep_reject "partial staging after acceptance" "submission failed" bash "$hpc" sweep
  rmdir "$serial/slurm.log" || exit 1
  expect_item "staging failure restores accounting" 0 "$expected" bash "$hpc" sweep-result
  # Reading an older candidate must still pick the original allocation.
  expect_item "candidate-specific accounting" 0 "=accounting: tasks=2 core_seconds=420 core_hours=0.116667" \
    REV="$candidate" ACCOUNT_IDS=4711 ACCOUNT_ROWS= bash "$hpc" sweep-result

  failed="=accounting: tasks=2 core_hours=unavailable
=$totals PASS=28 FAIL=0 ERROR=0"
  expect_item "nonzero sacct with output" 2 "$failed" ACCOUNT_STATUS=9 bash "$hpc" sweep-result
  cat > "$stub/python3" <<'SH'
#!/bin/bash
if [ "${2-}" = summary ] || [ "${2-}" = submit ]; then export PATH=/nonexistent; fi
exec "$ACCOUNT_PYTHON" "$@"
SH
  chmod +x "$stub/python3" || exit 1
  expect_item "no accounting executable" 2 "$failed" ACCOUNT_PYTHON="$(command -v python3)" bash "$hpc" sweep-result
  sweep_reject "failed launch after acceptance" "submission failed" ACCOUNT_PYTHON="$(command -v python3)" bash "$hpc" sweep
  rm "$stub/python3" || exit 1
  expect_item "failed launch restores accounting" 0 "$expected" bash "$hpc" sweep-result
  for bad in '' '715_0|RUNNING|30|6' '715_0|TIMEOUT|30|6\n715_0|COMPLETED|30|6' \
    '715_0|COMPLETED|-1|6' '715_0|COMPLETED|9.5|6' '715_0|COMPLETED|30|0' '715_0|COMPLETED|30|' \
    '715_0|COMPLETED|0|0' '715_0|CANCELLED|10|0' '715_0|TIMEOUT|18446744073709551616|8' \
    '715_0|COMPLETED|60|-2' '715_0|PENDING|0|2' '715_0|CANCELLED by login7|0|2' \
    '715_0|COMPLETED|30|6|4' '715_0|login7|30|6' '715_00|COMPLETED|30|6' '715_0.batch|COMPLETED|30|6' \
    '715_0|COMPLETED|30|\0377'; do
    n=$((n+1))
    printf '715_1|COMPLETED|45|4\n%b\n' "$bad" > "$ACCOUNT_ROWS"
    expect_item "invalid allocation row $n" 2 "$failed
=task: experiment=exp1 accounting unavailable
=task: experiment=exp2 state=COMPLETED elapsed_seconds=45 cpus=4" bash "$hpc" sweep-result
  done
  printf '%s\n' '715_0|FAILED|2|3' '715_1|CANCELLED|0|0' > "$ACCOUNT_ROWS"
  expect_item "non-timeout terminal states" 0 "=task: experiment=exp1 state=FAILED elapsed_seconds=2 cpus=3
=task: experiment=exp2 state=CANCELLED elapsed_seconds=0 cpus=0
=accounting: tasks=2 core_seconds=6 core_hours=0.001667" bash "$hpc" sweep-result
  printf '%s\n' '715_0|COMPLETED|30|6' '715_1|COMPLETED|45|4' > "$ACCOUNT_ROWS"
  cp "$prior/0.tsv" "$tmp/manifest" && cp "$prior/1.tsv" "$prior/0.tsv" || exit 1
  expect_item "wrong experiment index" 2 "$failed
=task: experiment=exp2 state=COMPLETED elapsed_seconds=45 cpus=4" bash "$hpc" sweep-result
  cp "$tmp/manifest" "$prior/0.tsv" && cp "$receipt/job-id" "$prior/job-id" || exit 1
  expect_item "mismatched receipt" 2 "$failed" bash "$hpc" sweep-result
  echo 715 > "$prior/job-id"
  expect_accept "remove task history" mv "$history" "$tmp/history"
  expect_item "missing submission history" 2 "$failed" bash "$hpc" sweep-result
  ln -s "$tmp/history" "$history" || exit 1
  expect_item "linked submission history" 2 "$failed" bash "$hpc" sweep-result
  rm "$history" && printf 'bad record' > "$history" || exit 1
  expect_item "partial submission history" 2 "$failed" bash "$hpc" sweep-result
  expect_accept "restore task history" mv "$tmp/history" "$history"
  cp "$history" "$tmp/valid" || exit 1
  : > "$job_tools/accounting"
  sed 's/exp1/exp3/g' "$tmp/valid" > "$history"
  expect_item "altered task history" 2 "$failed" bash "$hpc" sweep-result
  sed '$d' "$tmp/valid" > "$history"
  expect_item "dropped last receipt" 2 "$failed" bash "$hpc" sweep-result
  cat "$tmp/valid" "$tmp/accepted" > "$history"
  expect_item "replayed old receipt" 2 "$failed" bash "$hpc" sweep-result
  expect_accept "never query stale allocations" test ! -s "$job_tools/accounting"
  mv "$tmp/valid" "$history" || exit 1
  git checkout --quiet "$candidate" || exit 1
}
sweep_accounting
