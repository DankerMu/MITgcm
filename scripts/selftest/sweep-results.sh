# shellcheck shell=bash disable=SC2154  # sourced in the sweep submission fixture
# The actual job script just ran exp1 in two modes and exp2 in one.
sweep_results() {
  local first="$jobs/exp1/input/single/$candidate/verdict" second="$jobs/exp1/input/mpi/$candidate/verdict"
  local last="$jobs/exp2/input/single/$candidate/verdict" totals="sweep: candidate=$candidate experiments=2 cases=3"
  local current="experiment=exp1 input=input runmode=single candidate=$candidate pin=$job_pin"
  local clean difference detail report previous
  detail=$(sed -n 2p "$first")
  clean="=oracle: PASS — $detail job=4711_0"
  expect_item "read real array records" 0 "$clean
=$totals PASS=3 FAIL=0 ERROR=0" EXPS="exp1 exp2" bash "$hpc" sweep-result
  expect_accept "real task summary repeats verbatim" test "$out" = "$subset_report"
  expect_accept "one line per task result, in order" test "$subset_report" = "scope: partial experiments=2
oracle: PASS — $detail job=4711_0
oracle: PASS — $(sed -n 2p "$second") job=4711_0
oracle: PASS — $(sed -n 2p "$last") job=4711_1
task: experiment=exp1 state=COMPLETED elapsed_seconds=90 cpus=4
task: experiment=exp2 state=COMPLETED elapsed_seconds=30 cpus=2
accounting: tasks=2 core_seconds=420 core_hours=0.116667
$totals PASS=3 FAIL=0 ERROR=0"

  # Read with invalid installation and scheduling settings, through a transport
  # that allows discovery and a single report but refuses any write.
  local -x ORIGINAL_STUB="$stub" REQUEST_LOG="$tmp/reads" PACKET="$tmp/reply"
  mkdir "$tmp/reads-only" || exit 1
  cat > "$tmp/reads-only/ssh" <<'SSH'
#!/bin/bash
export PATH="$ORIGINAL_STUB:$PATH"
case "$*" in
  *" summary "*)
    echo read >> "$REQUEST_LOG"
    echo "zoltan on quartz"
    case "${REPLY_TEST-}" in
      replay) cat "$PACKET" ;;
      manifest) cmd=${!#}; exec "$ORIGINAL_STUB/ssh" "${@:1:$#-1}" "${cmd/exp1/exp3}" ;;
      cut) "$ORIGINAL_STUB/ssh" "$@" | sed 's/.$//' ;;
      corrupt) "$ORIGINAL_STUB/ssh" "$@" | sed 's/PASS/FAIL/g' ;;
      empty) exit 0 ;;
      failed) "$ORIGINAL_STUB/ssh" "$@"; exit 255 ;;
      *) "$ORIGINAL_STUB/ssh" "$@" | tee "$PACKET" ;;
    esac ;;
  *"sinfo "*|"-G "*) exec "$ORIGINAL_STUB/ssh" "$@" ;;
  *) echo write >> "$REQUEST_LOG"; exit 255 ;;
esac
SSH
  chmod +x "$tmp/reads-only/ssh" || exit 1
  cp "$first" "$tmp/previous-verdict" && cp constraints.yaml "$tmp/pristine" || exit 1
  rewrite_constraint '^    openmpi_sha256: .*$' '    openmpi_sha256: "broken"'
  rewrite_constraint '^      max_core_hours: .*$' '      max_core_hours: 0'
  rewrite_constraint '^    genmake_flags: .*$' ''
  stub="$tmp/reads-only" expect_item "read independently of setup" 0 "=$totals PASS=3 FAIL=0 ERROR=0" \
    MITGCM_HPC_CPUS=invalid MITGCM_HPC_OPTFILE="../invalid" make -s sweep-result EXPS="exp1 exp2"
  expect_exact "one read-only request" 0 "==read" cat "$REQUEST_LOG"
  expect_accept "read preserved verdict" cmp "$tmp/previous-verdict" "$first"
  cp "$tmp/pristine" constraints.yaml || exit 1
  for report in replay cut corrupt empty failed manifest; do
    previous="invalid sweep reply"
    if [ "$report" = failed ] || [ "$report" = manifest ]; then previous="cannot read sweep results"; fi
    stub="$tmp/reads-only" expect_item "bad report $report" 2 "==oracle: $previous" \
      REPLY_TEST="$report" EXPS="exp1 exp2" bash "$hpc" sweep-result
  done

  # A genuine difference, then an unavailable case, in both orders.
  mv "$jobs" "$tmp/saved-jobs" && cp -R "$tmp/saved-jobs" "$jobs" || exit 1
  if [ "$(id -u)" -ne 0 ]; then
    chmod 000 "$first" || exit 1
    expect_item "unreadable record" 2 "=oracle: ERROR — $current files=0 — invalid verdict job=unknown
=$totals PASS=2 FAIL=0 ERROR=1" EXPS="exp1 exp2" bash "$hpc" sweep-result
    chmod 600 "$first" || exit 1
  fi
  difference="$current files=unknown — exp1: candidate $candidate differs from pin $job_pin"
  printf 'FAIL\n%s\n' "$difference" > "$first"
  expect_item "one difference" 1 "=oracle: FAIL — $difference job=unknown
=$totals PASS=2 FAIL=1 ERROR=0" EXPS="exp1 exp2" bash "$hpc" sweep-result
  expect_item "make reports a difference" 2 "=$totals PASS=2 FAIL=1 ERROR=0" make -s sweep-result EXPS="exp1 exp2"
  printf 'ERROR\n%s files=0 — broken on login7 in %s\n' "${current/single/mpi}" "$item_dir" > "$second"
  expect_item "error after difference" 2 "=oracle: ERROR — ${current/single/mpi} files=0 — broken on <cluster-host> in <cluster-dir> job=unknown
=$totals PASS=1 FAIL=1 ERROR=1" EXPS="exp1 exp2" bash "$hpc" sweep-result
  printf 'FAIL\n%s files=0 — the candidate build or run failed\n' "${current/exp1/exp2}" > "$last"
  rm "$first" || exit 1
  expect_item "difference after errors" 2 "=oracle: ERROR — $current files=0 — missing verdict job=unknown
=oracle: FAIL — ${current/exp1/exp2} files=0 — the candidate build or run failed job=unknown
=$totals PASS=0 FAIL=1 ERROR=2" EXPS="exp1 exp2" bash "$hpc" sweep-result

  # Use the serial tasks to test independent damage in a single request.
  local fault number=0 selected="" expected="" path id reason record
  for fault in status empty missing extra tail cut blank fields experiment input mode candidate pin \
      no-proof file-count monitor zero junk ready encoding directory symlink parent-link control wrong-proof build duplicate-build; do
    number=$((number + 1))
    selected="$selected $number"
    id="experiment=$number input=input runmode=single candidate=$candidate pin=$job_pin"
    path="$jobs/$number/input/single/$candidate/verdict"
    reason="$number: candidate $candidate reproduces pin $job_pin — compare: 1 monitor lines and 4 files identical."
    record="PASS
$id files=4 — $reason"
    case "$fault" in
      status) record=${record/PASS/OTHER} ;;
      empty) record="" ;;
      missing) record=PASS ;;
      extra) record="$record"$'\nthird' ;;
      tail) printf '%s\ntail' "$record" > "$path" ;;
      cut) printf '%s' "$record" > "$path" ;;
      blank) record="FAIL"$'\n'"$id files=0 —   " ;;
      fields) record="FAIL"$'\n'"$id files=1x — broken" ;;
      build) record=${record/files=/build=other files=} ;;
      duplicate-build) record=${record/files=/build=pure build=hybrid files=} ;;
      experiment) record=${record/experiment=$number/experiment=1} ;;
      input) record=${record/input=input/input=other} ;;
      mode) record=${record/runmode=single/runmode=double} ;;
      candidate) record=${record/candidate=$candidate/candidate=$job_same} ;;
      pin) record=${record/pin=$job_pin/pin=$job_same} ;;
      no-proof) record=${record% — compare:*} ;;
      file-count) record=${record/files=4/files=5} ;;
      monitor) record=${record/1 monitor/0 monitor} ;;
      zero) record=${record/files=4/files=0}; record=${record/4 files/0 files} ;;
      junk) record="$record trailing" ;;
      ready) record="PASS"$'\n'"reference for $number at $candidate is ready" ;;
      encoding) printf 'FAIL\n%s files=0 — broken\377\n' "$id" > "$path" ;;
      control) record="ERROR"$'\n'"$id files=0 — invalid"$'\r' ;;
      wrong-proof) record=${record/reproduces pin $job_pin/reproduces pin $job_same} ;;
      directory) rm "$path" && mkdir "$path" || exit 1 ;;
      symlink|parent-link)
        if [ "$fault" = parent-link ]; then path=${path%/*}; fi
        mv "$path" "$tmp/$fault" && ln -s "$tmp/$fault" "$path" || exit 1 ;;
    esac
    case "$fault" in
      cut|tail|encoding|directory|symlink|parent-link) ;;
      *) printf '%s\n' "$record" > "$path" ;;
    esac
    expected="$expected=oracle: ERROR — $id files=0 — invalid verdict job=unknown"$'\n'
  done
  expect_item "damaged records do not mask valid ones" 2 "${expected}=sweep: candidate=$candidate experiments=28 cases=28 PASS=1 FAIL=0 ERROR=27" \
    EXPS="$selected 52" bash "$hpc" sweep-result
  mv "$jobs" "$tmp/damaged-jobs" && mv "$tmp/saved-jobs" "$jobs" || exit 1

  # Neither a successful scheduler exit nor an unconfirmed submission is proof.
  expect_item "successful job without verdict" 2 "missing verdict
cases=1 PASS=0 FAIL=0 ERROR=1" EXPS=exp2 STUB_ACTION=skip bash "$hpc" sweep
  for report in no-receipt bad-receipt; do
    expect_item "$report after submission" 2 "=oracle: cannot read sweep results" EXPS=exp2 \
      STUB_ACTION="$report" STUB_WATCH="$tmp/$report" bash -o pipefail -c 'bash scripts/oracle/hpc.sh sweep | tee "$STUB_WATCH"'
  done
}
sweep_results
