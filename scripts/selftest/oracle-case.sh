# shellcheck shell=bash disable=SC2154  # fixtures from test-guardrails.sh and oracle-job.sh
# Exercise the real uploads and the job through the stub scheduler in section 16.
job_git checkout --quiet same
cd "$job_source" || exit 1
cp -R "$fx/scripts" "$fx/constraints.yaml" "$fx/Makefile" . || exit 1
rewrite_constraint '^    pin: .*$' "    pin: \"$job_pin\""
rewrite_constraint '^    smoke_experiment: .*$' '    smoke_experiment: "exp1"'
rewrite_constraint '^    openmpi_version: .*$' "    openmpi_version: \"$mpi_version\""
rewrite_constraint '^    openmpi_sha256: .*$' "    openmpi_sha256: \"$mpi_digest\""
item_dir="$tmp/scratch/zoltan/cases"
item_jobs="$item_dir/jobs/exp1"
item_pin="$item_jobs/input/single/$job_pin"
item_ref="reference for exp1 input=input runmode=single at $job_pin"
item_retry="make oracle-ref EXP=exp1 INPUT=input RUNMODE=single"
item_calls="$job_tools/submissions"

# expect_item NAME STATUS TEXTS [VAR=VALUE...] CMD... — also guard every read
# against accidental submission and every preparation against a verdict.
expect_item() {
  local label="$1" code="$2" expected="$3"
  shift 3
  : > "$item_calls"
  expect_exact "oracle case: $label" "$code" "$expected" on_stub MITGCM_HPC_HOST=hidden-alias \
    MITGCM_HPC_DIR="$item_dir" MITGCM_HPC_OPTFILE=fixture_a STUB_TOOLS="$job_tools" "$@"
  if leaks "$out" > /dev/null ||
    { [[ " $* " = *" result "* || " $* " = *" compare-result "* ]] && [ -s "$item_calls" ]; } ||
    { [[ " $* " = *" ref "* || " $* " = *" oracle-ref "* ]] && [[ $out = *PASS* || $out = *FAIL* || $out = *ERROR* || $out = *compare-result* ]]; }; then
    echo "FAIL  oracle case: $label — leaked a name, submitted on read or reported a verdict for a reference"
    fail=$((fail + 1))
  fi
}

# Preparation must leave both the absence and the presence of a pin verdict intact.
expect_item "prepare without a comparison" 0 "=oracle: $item_ref is ready" make -s oracle-ref
expect_item "no verdict after preparation" 2 "no verdict recorded" bash "$hpc" result exp1 "$job_pin"
mkdir -p "$item_pin"
# Before the records were separated, a reference alone could leave a PASS here.
printf 'PASS\nreference for exp1 at %s is ready\n' "$job_pin" > "$item_pin/verdict"
printf 'oracle: PASS — reference for exp1 at %s is ready\n' "$job_pin" > "$item_pin/slurm.log"
cp -R "$item_pin" "$tmp/previous-preparation"
for item_stage in before after; do
  if [ "$item_stage" = after ]; then
    expect_item "prepare over a previous readiness record" 0 "=oracle: $item_ref is ready" make -s oracle-ref
  fi
  expect_item "ignore previous readiness $item_stage preparation" 2 "no verdict recorded" bash "$hpc" result exp1 "$job_pin"
  expect_accept "oracle case: no readiness PASS from the log $item_stage preparation" test "${out#*PASS}" = "$out"
  expect_accept "oracle case: keep previous files $item_stage preparation" diff -r "$tmp/previous-preparation" "$item_pin"
done
item_success="exp1: candidate $job_pin reproduces pin $job_pin — compare: 1 monitor lines and 2 state files identical."
printf 'PASS\n%s\n' "$item_success" > "$item_pin/verdict"
echo "comparison log" > "$item_pin/slurm.log"
expect_item "preserve earlier comparison at the pin" 0 "=comparison log
=oracle: PASS — $item_success" bash "$hpc" result exp1 "$job_pin"
printf 'FAIL\noriginal disagreement\n' > "$item_pin/verdict"
echo original > "$item_pin/slurm.log"
: > "$JOB_BUILDS"
expect_item "prepare again from cache" 0 "=oracle: $item_ref is ready" make -s oracle-ref EXP=exp1 INPUT=input RUNMODE=single
expect_accept "oracle case: cached preparation did not build" test ! -s "$JOB_BUILDS"
expect_item "preserve pin verdict and log" 1 "=original
=oracle: FAIL — original disagreement" bash "$hpc" result exp1 "$job_pin"
expect_item "no fresh preparation" 2 "no valid preparation" STUB_ACTION=skip bash "$hpc" ref exp1
expect_item "malformed preparation" 2 "no valid preparation" STUB_ACTION=malformed bash "$hpc" ref exp1
expect_item "another item's preparation" 2 "no valid preparation" STUB_ACTION=mismatch bash "$hpc" ref exp1
expect_item "failed job despite a ready record" 2 "no valid preparation" STUB_ACTION=failed bash "$hpc" ref exp1
expect_item "reference connection dropped" 2 "re-run '$item_retry'" STUB_ACTION=drop bash "$hpc" ref exp1
expect_item "retry preparation" 0 "=oracle: $item_ref is ready" bash "$hpc" ref exp1
expect_accept "oracle case: retry did not rebuild" test ! -s "$JOB_BUILDS"

# Each comparison and its readback must name the exact same item and outcome.
item_reference=$job_pin
compare_item() {
  local label="$1" code="$2" line="=oracle: $3 — experiment=exp1 input=input runmode=single candidate=$4 pin=$item_reference files=$5 — $6"
  expect_item "$label" "$code" "$line" bash "$hpc" compare exp1 "$4" input single
  expect_item "$label readback" "$code" "$line" bash "$hpc" result exp1 "$4"
  if [ "$code" -eq 1 ]; then # make maps a recipe's exit 1 to exit 2
    expect_item "$label readback by revision through make" 2 "$line" make -s compare-result REV="$4"
  fi
}
# Format fields directly: a pin ending in 4 also contains "4 files=".
expected_pass() {
  echo "=oracle: PASS — experiment=$1 input=input runmode=$2 candidate=$job_same pin=$job_pin files=$3 — $1: candidate $job_same reproduces pin $job_pin — compare: 1 monitor lines and $3 files identical."
}
item_pass=$(expected_pass exp1 single 4)
item_mpi=$(expected_pass exp1 mpi 28)
expect_item "defaults" 0 "$item_pass" make -s compare
expect_item "explicit defaults" 0 "$item_pass" make -s compare-result EXP=exp1 INPUT=input RUNMODE=single REV="$job_same"
expect_item "MPI bad download" 2 "stage Open MPI" MPI_BAD_PAYLOAD=1 make -s compare RUNMODE=mpi
expect_accept "MPI bad archive not submitted" test ! -s "$item_calls"
expect_item "MPI comparison" 0 "$item_mpi
project Open MPI $mpi_version built" make -s compare RUNMODE=mpi
expect_item "MPI preparation" 0 "=oracle: ${item_ref/single/mpi} is ready
=oracle: project Open MPI $mpi_version" make -s oracle-ref RUNMODE=mpi
expect_item "MPI readback" 0 "$item_mpi" make -s compare-result RUNMODE=mpi
expect_item "single readback after MPI" 0 "$item_pass" make -s compare-result
expect_accept "MPI fetched once after bad download" test "$(cat "$job_root/fetches")" = $'fetch\nfetch'
rewrite_constraint '^    openmpi_sha256: .*$' '    openmpi_sha256: "broken"'
expect_item "bad digest" 2 "invalid Open MPI" make -s compare RUNMODE=mpi
expect_item "bad MPI settings bypassed on readback" 0 "$item_mpi" make -s compare-result RUNMODE=mpi
expect_item "bad MPI settings bypassed for single" 0 "$item_pass" make -s compare
rewrite_constraint '^    openmpi_sha256: .*$' "    openmpi_sha256: \"$mpi_digest\""
rewrite_constraint '^    openmpi_version: .*$' '    openmpi_version: "../4"'
expect_item "bad MPI version" 2 "invalid Open MPI" make -s oracle-ref RUNMODE=mpi
rewrite_constraint '^    openmpi_version: .*$' "    openmpi_version: \"$mpi_version\""

# Only this checkout's current MPI node can constrain a new submission.
git config --file "$tmp/global" mitgcm.mpiNode qn070 || exit 1
expect_item "MPI ignores global node" 0 "$item_mpi" GIT_CONFIG_GLOBAL="$tmp/global" make -s compare RUNMODE=mpi
job_git config --local mitgcm.mpiNode qn07
expect_item "MPI selects one node" 0 "$item_mpi" STUB_NODE=qn07 bash -x "$hpc" compare exp1 HEAD input mpi
expect_item "MPI preparation selects node" 0 "=oracle: ${item_ref/single/mpi} is ready" STUB_NODE=qn07 make -s oracle-ref RUNMODE=mpi
expect_item "single ignores MPI node" 0 "$item_pass" make -s compare
expect_item "previous node no longer listed" 2 "mitgcm.mpiNode" STUB_NODES=qn070 make -s compare RUNMODE=mpi
expect_accept "oracle case: no submission for a stale node" test ! -s "$item_calls"
job_git config --local --add mitgcm.mpiNode ""
expect_item "multiple MPI nodes" 2 "mitgcm.mpiNode" make -s oracle-ref RUNMODE=mpi
expect_accept "oracle case: no submission for multiple nodes" test ! -s "$item_calls"
for item_node in "" "qn07,qn070" $'qn07\n' "qn07.quartz.example" "qn07;exit"; do
  job_git config --local --replace-all mitgcm.mpiNode "$item_node"
  expect_item "invalid MPI node" 2 "mitgcm.mpiNode" make -s compare RUNMODE=mpi
  expect_accept "oracle case: no submission for invalid node" test ! -s "$item_calls"
done
expect_item "MPI readback ignores bad node" 0 "$item_mpi" make -s compare-result RUNMODE=mpi
job_git config --local --unset-all mitgcm.mpiNode
expect_item "select another experiment" 0 "$(expected_pass exp2 single 4)" make -s compare EXP=exp2
expect_item "read another experiment" 0 "$(expected_pass exp2 single 4)" make -s compare-result EXP=exp2
expect_item "prepare another experiment" 0 "=oracle: ${item_ref/exp1/exp2} is ready" make -s oracle-ref EXP=exp2
compare_item "different output" 1 FAIL "$job_different" 4 "exp1: candidate $job_different differs from pin $job_pin"
compare_item "broken candidate" 1 FAIL "$job_broken" 0 "the candidate build or run failed"
compare_item "incomplete comparison" 2 ERROR "$job_pipe" unknown "exp1: the comparator could not compare the runs"
expect_item "comparison dropped" 2 "make compare-result EXP=exp1 INPUT=alt RUNMODE=mpi REV=$job_different" \
  STUB_ACTION=drop bash "$hpc" compare exp1 "$job_different" alt mpi

for item_pair in alt/single input/mth input/unknown; do
  item_input=${item_pair%/*} item_mode=${item_pair#*/}
  item_id="exp1 input=$item_input runmode=$item_mode"
  item_error="=oracle: ERROR — experiment=$item_id candidate=$job_different pin=$job_pin files=0 — unsupported input or run mode"
  expect_item "unsupported $item_pair" 2 "$item_error" make -s compare EXP=exp1 REV="$job_different" INPUT="$item_input" RUNMODE="$item_mode"
  expect_item "unsupported $item_pair readback" 2 "$item_error" bash "$hpc" result exp1 "$job_different" "$item_input" "$item_mode"
  expect_item "unsupported preparation $item_pair" 2 "reference for $item_id at $job_pin: unsupported input or run mode" \
    make -s oracle-ref EXP=exp1 INPUT="$item_input" RUNMODE="$item_mode"
  mkdir -p "$item_jobs/$item_pair/$job_same"
  printf 'PASS\n%s\n' "$item_pair" > "$item_jobs/$item_pair/$job_same/verdict"
  expect_item "stored $item_pair" 0 "=oracle: PASS — $item_pair" make -s compare-result INPUT="$item_input" RUNMODE="$item_mode"
done
expect_item "no fallback to a sibling" 2 "no verdict recorded" bash "$hpc" result exp1 "$job_same" alt mpi
expect_item "redact a name in preparation output" 2 "input=<cluster-host>" bash "$hpc" ref exp1 hidden-alias
expect_item "redact a name in retry advice" 2 "INPUT=<cluster-user>" STUB_ACTION=drop bash "$hpc" ref exp1 zoltan
expect_item "bad experiment" 2 "invalid experiment" make -s oracle-ref EXP=.
expect_item "bad input name" 2 "invalid input" make -s compare INPUT=..
expect_item "bad run mode" 2 "invalid run mode" make -s oracle-ref RUNMODE=../single
expect_item "embedded newline" 2 "invalid input" bash "$hpc" result exp1 HEAD $'input\nother'
expect_item "shell metacharacters" 2 "invalid run mode" make -s compare 'RUNMODE=single"; touch escaped; echo "'
expect_item "literal make argument" 2 "invalid input" make -s compare 'INPUT=$(shell touch escaped)'
expect_accept "oracle case: make passed a literal argument" test ! -e escaped

rm -f "$item_jobs/input/single/$job_broken/verdict" || exit 1
item_reference=$job_broken
rewrite_constraint '^    pin: .*$' "    pin: \"$job_broken\""
expect_item "broken reference" 2 "reference for exp1 input=input runmode=single at $job_broken: the reference build or run failed" \
  bash "$hpc" ref exp1
expect_accept "oracle case: reference failure left no verdict" test ! -e "$item_jobs/input/single/$job_broken/verdict"
compare_item "broken reference during comparison" 2 ERROR "$job_same" 0 "the reference build or run failed"
item_reference=$job_disabled
rewrite_constraint '^    pin: .*$' "    pin: \"$job_disabled\""
expect_item "disabled package during preparation" 2 "genmake2 disabled packages: mnc" make -s oracle-ref
expect_accept "oracle case: no verdict from disabled preparation" test ! -e "$item_jobs/input/single/$job_disabled/verdict"
compare_item "disabled package during comparison" 2 ERROR "$job_same" 0 \
  "the reference build or run failed: genmake2 disabled packages: mnc"
cd "$fx" || exit 1
