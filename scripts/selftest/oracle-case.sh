# shellcheck shell=bash disable=SC2154  # fixtures from test-guardrails.sh and oracle-job.sh
# Exercise the real uploads and the job through the stub scheduler in section 16.
# The alternate cases exercise the actual uploaded job with both revisions
# in a separate family, leaving the ordinary pin and its output unchanged.
job_git checkout --quiet pin
touch "$job_exp/code/inspect-inputs"
echo package > "$job_exp/input/data.pkg"
echo netcdf > "$job_exp/input/data.mnc"
mkdir -p "$job_exp"/input.{Choice,Fill,Local,Delegate,Skip,Disabled,Fail,Empty}
touch "$job_exp/input.Empty/.keep"
echo 2.50 > "$job_exp/input.Choice/data"
echo ordinary > "$job_exp/input.Choice/data.exch2"
echo override > "$job_exp/input.Choice/data.exch2.mpi"
echo alternate > "$job_exp/input.Fill/data.pkg"
echo local > "$job_exp/input.Local/data.exch2"
commit_job without-script
job_plain=$job_sha
printf '#!/bin/sh\necho main >> inputs.log\n' > "$job_exp/input/prepare_run"
printf '#!/bin/sh\necho choice >> inputs.log\n' > "$job_exp/input.Choice/prepare_run"
printf '#!/bin/sh\necho delegate >> inputs.log\n../input/prepare_run\n' > "$job_exp/input.Delegate/prepare_run"
printf '#!/bin/sh\nexit 0\n' > "$job_exp/input.Skip/prepare_run"
printf '#!/bin/sh\necho preparation-stopped >&2\nexit 7\n' > "$job_exp/input.Fail/prepare_run"
chmod +x "$job_exp"/input*/prepare_run
echo 'exit 7' > "$job_exp/input.Disabled/prepare_run"
commit_job alternatives
job_alternatives=$job_sha
echo "unchanged" > "$job_exp/code/NOTES"
commit_job alternate-same
job_alike=$job_sha
echo 2.51 > "$job_exp/input.Choice/data"
commit_job alternate-different
job_changed=$job_sha
job_git checkout --quiet alternatives
cp "$job_exp"/input.{Fail,Choice}/prepare_run
commit_job alternate-fails
job_fails=$job_sha
job_git checkout --quiet alternatives
printf 'input.Choice export-ignore\n' > "$job_exp/.gitattributes"
commit_job excluded-choice
job_excluded=$job_sha
job_git checkout --quiet alternatives
mkdir "$job_exp/tr_run.Choice" && touch "$job_exp/tr_run.Choice/old-output"
commit_job occupied-run
job_occupied=$job_sha
job_git checkout --quiet alternatives
job_git rm -qr verification/exp1/input.Choice
commit_job missing-choice
job_absent=$job_sha
echo "file, not directory" > "$job_exp/input.Choice"
commit_job choice-file
job_file=$job_sha
job_git checkout --quiet alternatives
job_git rm -qr verification/exp1/input
commit_job missing-primary
job_missing_main=$job_sha

job_git checkout --quiet same
cd "$job_source" || exit 1
cp -R "$fx/scripts" "$fx/constraints.yaml" "$fx/Makefile" . || exit 1
rewrite_constraint '^    pin: .*$' "    pin: \"$job_pin\""
rewrite_constraint '^    smoke_experiment: .*$' '    smoke_experiment: "exp1"'
rewrite_constraint '^    openmpi_version: .*$' "    openmpi_version: \"$mpi_version\""
rewrite_constraint '^    openmpi_sha256: .*$' "    openmpi_sha256: \"$mpi_digest\""
netcdf_pins 4.6+fixture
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
    { [[ " $* " = *" result "* || " $* " = *" compare-result "* || " $* " = *" sweep-result "* ]] && [ -s "$item_calls" ]; } ||
    { [[ " $* " = *" ref "* || " $* " = *" oracle-ref "* ]] && [[ $out = *PASS* || $out = *FAIL* || $out = *ERROR* || $out = *compare-result* ]]; }; then
    echo "FAIL  oracle case: $label — leaked a name, submitted on read or reported a verdict for a reference"
    fail=$((fail + 1))
  fi
}

# Preparation must leave both the absence and the presence of a pin verdict intact.
expect_item "prepare without a comparison" 0 "=oracle: $item_ref is ready" make -s oracle-ref
expect_item "no verdict after preparation" 2 "no verdict recorded" bash "$hpc" result exp1 "$job_pin"
expect_item "sweep does not count readiness" 2 "=oracle: ERROR — experiment=exp1 input=input runmode=single candidate=$job_pin pin=$job_pin files=0 — missing verdict job=unknown
=sweep: candidate=$job_pin experiments=1 cases=2 PASS=0 FAIL=0 ERROR=2" REV="$job_pin" EXPS=exp1 bash "$hpc" sweep-result
mkdir -p "$item_pin"
# Before the records were separated, a reference alone could leave a PASS here.
printf 'PASS\nreference for exp1 at %s is ready\n' "$job_pin" > "$item_pin/verdict"
printf 'oracle: PASS — reference for exp1 at %s is ready\n' "$job_pin" > "$item_pin/slurm.log"
cp -R "$item_pin" "$tmp/previous-preparation"
expect_item "sweep rejects a historical readiness PASS" 2 "invalid verdict
cases=2 PASS=0 FAIL=0 ERROR=2" make -s sweep-result REV="$job_pin" EXPS=exp1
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

# SSH or the login shell can exit before job.sh records anything.
missing_receipt() {
  local label="$1" code="$2" message="oracle: cannot prepare NetCDF Fortran on the login node"
  shift 2
  expect_item "$label" 2 "=$message" STUB_PREFLIGHT="$code" bash "$hpc" "$@"
  expect_accept "$label hides the previous record" test "$out" = "$message"
  expect_accept "$label never submitted" test ! -s "$item_calls"
}
for prior in PASS FAIL; do
  printf '%s\nprevious comparison\n' "$prior" > "$item_pin/verdict"
  missing_receipt "early SSH exit over $prior" 2 compare exp1 "$job_pin"
done
missing_receipt "missing success receipt" 0 compare exp1 "$job_pin"
nc_preparation="$item_dir/references/exp1/input/single/$job_pin/preparation"
printf 'unavailable\nprevious preparation\n' > "$nc_preparation"
missing_receipt "early reference exit" 2 ref exp1
expect_item "early reference preserved comparison" 1 "=oracle: FAIL — previous comparison" bash "$hpc" result exp1 "$job_pin"

# Each comparison and its readback must name the exact same item and outcome.
item_reference=$job_pin
compare_item() {
  local label="$1" code="$2" line="=oracle: $3 — experiment=exp1 input=input runmode=single candidate=$4 pin=$item_reference build=pure files=$5 — $6"
  expect_item "$label" "$code" "$line" bash "$hpc" compare exp1 "$4" input single
  expect_item "$label readback" "$code" "$line" bash "$hpc" result exp1 "$4"
  if [ "$code" -eq 1 ]; then # make maps a recipe's exit 1 to exit 2
    expect_item "$label readback by revision through make" 2 "$line" make -s compare-result REV="$4"
  fi
}
# Format fields directly: a pin ending in 4 also contains "4 files=".
expected_pass() {
  local input=${4:-input} cand=${5:-$job_same} pin=${6:-$job_pin}
  echo "=oracle: PASS — experiment=$1 input=$input runmode=$2 candidate=$cand pin=$pin build=${7:-pure} files=$3 — $1: candidate $cand reproduces pin $pin — compare: 1 monitor lines and $3 files identical."
}
item_pass=$(expected_pass exp1 single 4)
item_mpi=$(expected_pass exp1 mpi 28)
. "$repo_root/scripts/selftest/sweep-submit.sh" || exit 1
expect_item "defaults" 0 "$item_pass" make -s compare
expect_item "explicit defaults" 0 "$item_pass" make -s compare-result EXP=exp1 INPUT=input RUNMODE=single REV="$job_same"
expect_accept "NetCDF fetched each package once" test "$(cat "$item_dir/fetches")" = \
  $'libnetcdff-dev_4.6+fixture_amd64.deb\nlibnetcdff7_4.6+fixture_amd64.deb'
expect_accept "NetCDF unpacked each package once" test "$(cat "$item_dir/extractions")" = $'unpack\nunpack'
for package in libnetcdff-dev libnetcdff7; do
  for archive in "$item_dir"/netcdf-fortran/*/"${package}_"*.deb; do
    mv "$archive" "$tmp/saved.deb" && echo bad > "$archive"
    : > "$JOB_BUILDS"
    expect_item "$package reference rejected" 2 "$package checksum" make -s oracle-ref
    expect_accept "$package reference never submitted" test ! -s "$item_calls"
    expect_item "$package kept comparison" 0 "$item_pass" make -s compare-result
    expect_item "$package comparison rejected" 2 "oracle: ERROR
files=0 — NetCDF Fortran: $package checksum" make -s compare
    expect_accept "$package comparison never submitted" test ! -s "$item_calls"
    expect_accept "$package never built" test ! -s "$JOB_BUILDS"
    expect_item "$package current error" 2 "oracle: ERROR
$package checksum" make -s compare-result
    expect_accept "$package no stale log" test "${out#*PASS}" = "$out"
    mv "$tmp/saved.deb" "$archive"
    expect_item "$package recovered" 0 "$item_pass" make -s compare
    cp "$archive" "$tmp/queued.deb"
    : > "$JOB_BUILDS"
    expect_item "$package damaged after reference submission" 2 "$package checksum" STUB_ACTION="$package" bash "$hpc" ref exp1
    expect_accept "$package reference submitted" test -s "$item_calls"
    expect_accept "$package unavailable on compute" grep -Fxq unavailable "$nc_preparation"
    expect_item "$package queued reference preserved comparison" 0 "$item_pass" make -s compare-result
    expect_item "$package preserved pin verdict" 1 "=oracle: FAIL — previous comparison" bash "$hpc" result exp1 "$job_pin"
    cp "$tmp/queued.deb" "$archive"
    nc_error="oracle: ERROR
files=0 — NetCDF Fortran: $package checksum"
    expect_item "$package damaged after comparison submission" 2 "$nc_error" STUB_ACTION="$package" bash "$hpc" compare exp1
    expect_accept "$package comparison submitted" test -s "$item_calls"
    expect_accept "$package refused before either build" test ! -s "$JOB_BUILDS"
    expect_item "$package queued error readback" 2 "$nc_error" make -s compare-result
    mv "$tmp/queued.deb" "$archive"
    expect_item "$package restored after submission" 0 "$item_pass" make -s compare
  done
done
for nc_prefix in "$item_dir"/netcdf-fortran/*/prefix; do
  cp "$nc_prefix/include/netcdf.mod" "$tmp/module"
  : > "$JOB_BUILDS"
  expect_item "NetCDF changed while queued" 2 "NetCDF Fortran: invalid prefix" STUB_ACTION=lost-module make -s compare
  expect_accept "queued job refused damaged prefix before any build" test ! -s "$JOB_BUILDS"
  expect_item "incomplete NetCDF" 2 "NetCDF Fortran: invalid prefix" make -s oracle-ref
  mv "$tmp/module" "$nc_prefix/include/netcdf.mod"
  echo forged > "$nc_prefix/lib/libnetcdff.a"
  expect_item "modified NetCDF" 2 "NetCDF Fortran: invalid prefix" make -s compare
  echo static > "$nc_prefix/lib/libnetcdff.a"
  ln -s libnetcdff.a "$nc_prefix/lib/libnetcdff.so"
  expect_item "shared NetCDF" 2 "NetCDF Fortran: invalid prefix" make -s compare
  rm "$nc_prefix/lib/libnetcdff.so"
done
netcdf_pins 4.7
for package in libnetcdff-dev libnetcdff7; do
  expect_item "$package bad download" 2 "NetCDF Fortran: $package checksum" NC_FAIL="$package" make -s compare
  expect_accept "$package bad download never submitted" test ! -s "$item_calls"
  expect_accept "$package verified both before extracting" test "$(cat "$item_dir/extractions")" = $'unpack\nunpack'
done
cp "$item_dir/fetches" "$tmp/fetches"
expect_item "readback without installed dependency" 2 "libnetcdff7 checksum" make -s compare-result
expect_accept "NetCDF readback never downloads" cmp "$item_dir/fetches" "$tmp/fetches"
for reason in download extraction; do
  expect_item "NetCDF $reason failure" 2 "NetCDF Fortran: $reason" NC_FAIL="$reason" make -s compare
  expect_accept "NetCDF $reason failed before submission" test ! -s "$item_calls"
done
expect_item "NetCDF version rebuild" 0 "$item_pass
$job_built" make -s compare
expect_item "NetCDF version hit" 0 "$item_pass
$job_cached" make -s compare
NC_RUNTIME=runtime2 netcdf_pins 4.7
expect_item "NetCDF runtime digest rebuild" 0 "$item_pass
$job_built" NC_RUNTIME=runtime2 make -s compare
netcdf_pins 4.6+fixture
expect_item "NetCDF original version hit" 0 "$item_pass
$job_cached" make -s compare
netcdf_pins ../4.7
expect_item "NetCDF unsafe version" 2 "NetCDF Fortran: invalid pin" make -s compare
expect_item "NetCDF invalid pin readback" 2 "NetCDF Fortran: invalid pin" make -s compare-result
netcdf_pins 4.6+fixture
expect_item "NetCDF restored pin" 0 "$item_pass" make -s compare
expect_item "MPI bad download" 2 "stage Open MPI" MPI_BAD_PAYLOAD=1 make -s compare RUNMODE=mpi
expect_accept "MPI bad archive not submitted" test ! -s "$item_calls"
expect_item "MPI comparison" 0 "$item_mpi
project Open MPI $mpi_version built" make -s compare RUNMODE=mpi
expect_item "MPI preparation" 0 "=oracle: ${item_ref/single/mpi} is ready
=oracle: project Open MPI $mpi_version" make -s oracle-ref RUNMODE=mpi
expect_item "MPI readback" 0 "$item_mpi" make -s compare-result RUNMODE=mpi
expect_item "sweep reads single-case comparisons" 0 "$item_pass job=unknown
$item_mpi job=unknown
=sweep: candidate=$job_same experiments=1 cases=2 PASS=2 FAIL=0 ERROR=0" make -s sweep-result EXPS=exp1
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
  item_reason="unsupported input or run mode"
  if [ "$item_input" = alt ]; then item_reason="missing input directory input.alt at $job_pin"; fi
  if [ "$item_mode" = mth ]; then item_reason="missing input/eedata.mth at $job_pin"; fi
  item_error="=oracle: ERROR — experiment=$item_id candidate=$job_different pin=$job_pin build=pure files=0 — $item_reason"
  expect_item "unsupported $item_pair" 2 "$item_error" make -s compare EXP=exp1 REV="$job_different" INPUT="$item_input" RUNMODE="$item_mode"
  expect_item "unsupported $item_pair readback" 2 "$item_error" bash "$hpc" result exp1 "$job_different" "$item_input" "$item_mode"
  expect_item "unsupported preparation $item_pair" 2 "reference for $item_id at $job_pin: $item_reason" \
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

# A prior candidate with its own recipe, selected through both configured keys.
cp constraints.yaml "$tmp/hybrid-settings"
rewrite_constraint '^      recipe: .*$' '      recipe: "cxx/another.sh"'
rewrite_constraint '^      entry_symbol: .*$' '      entry_symbol: "configured_driver_"'
hybrid_other=$(job_git rev-parse hybrid-other)
hybrid_pass=$(expected_pass exp2 single 4 input "$hybrid_other" "$job_pin" hybrid)
expect_item "configured hybrid" 0 "$hybrid_pass" HYBRID_ENTRY=configured_driver_ make -s compare EXP=exp2 REV="$hybrid_other"
expect_item "configured hybrid readback" 0 "$hybrid_pass" make -s compare-result EXP=exp2 REV="$hybrid_other"
expect_item "configured hybrid summary" 0 "$hybrid_pass job=unknown" make -s sweep-result EXPS=exp2 REV="$hybrid_other"
hybrid_record="$item_dir/jobs/exp2/input/single/$hybrid_other/verdict"
cp "$hybrid_record" "$tmp/hybrid-verdict"
for corruption in 's/build=hybrid/build=other/' 's/files=4/files=3/' 's/input=input/input=Wrong/'; do
  sed "$corruption" "$tmp/hybrid-verdict" > "$hybrid_record"
  expect_item "damaged hybrid $corruption" 2 "invalid verdict" make -s compare-result EXP=exp2 REV="$hybrid_other"
done
modern=${hybrid_pass#=oracle: PASS — }
state=${modern/ files identical/ state files identical}
for proof in historical count wrong-input build provenance damaged damaged-origin short-origin; do
  detail=${state/ build=hybrid/}
  case "$proof" in
    count) detail=${detail/files=4/files=3} ;;
    wrong-input) detail=${detail/input=input/input=Wrong} ;;
    build) detail=$state ;;
    damaged*) detail=${modern#e} ;;
    short-origin) detail=unstructured ;;
  esac
  printf 'PASS\n%s\n' "$detail" > "$hybrid_record"
  if [ "$proof" = provenance ] || [[ $proof = *-origin ]]; then
    printf 'PASS\n%s\ncompare 810\n' "$detail" | shasum -a 256 | awk '{print $1, "compare 810"}' >> "$hybrid_record"
  fi
  if [ "$proof" = historical ]; then
    expect_item "state file proof" 0 "=oracle: PASS — $detail" make -s compare-result EXP=exp2 REV="$hybrid_other"
    expect_exact "no state proof on submission" 2 "invalid verdict" uv run --offline --no-project -- python \
      scripts/oracle/sweep.py record exp2 input single "$hybrid_other" compare < "$hybrid_record"
  else
    expect_item "reject $proof" 2 "invalid verdict" make -s compare-result EXP=exp2 REV="$hybrid_other"
  fi
  expect_item "sweep rejects $proof" 2 "invalid verdict" make -s sweep-result EXPS=exp2 REV="$hybrid_other"
done
mv "$tmp/hybrid-verdict" "$hybrid_record"
expect_item "hybrid generator tail" 1 "generator on <cluster-host>
recipe failed" HYBRID_FAULT=failed bash "$hpc" compare exp2 "$hybrid_other"
expect_accept "hybrid log is bounded" test "${out#*outside-tail}" = "$out"
for key in recipe entry_symbol; do
  cp "$tmp/hybrid-settings" constraints.yaml
  rewrite_constraint "^      $key: .*$" ""
  expect_item "missing hybrid $key" 2 "hybrid.$key" make -s compare
  expect_accept "missing $key stops submission" test ! -s "$item_calls"
  cp "$tmp/hybrid-settings" constraints.yaml
  rewrite_constraint "^      $key: .*$" "      $key: ../invalid"
  expect_item "invalid hybrid $key" 2 "invalid hybrid settings" make -s compare
  expect_accept "invalid $key stops submission" test ! -s "$item_calls"
done
cp "$tmp/hybrid-settings" constraints.yaml
for file in main.F glue.h; do
  expect_item "configured glue $file" 1 "missing entry symbol" HYBRID_FAULT=absent bash "$hpc" compare exp2 "src-$file"
done
expect_item "cannot stage build rules" 2 "cannot upload build rules" STUB_DROP='*build.sh*' make -s compare
expect_item "cannot stage hybrid settings" 2 "cannot upload hybrid settings" STUB_DROP='*hybrid.pin*' make -s compare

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

# Observe the linked inputs from the stub model. Compare the cached reference
# with literal paths and values: two identically wrong runs must not pass.
input_pin() {
  rewrite_constraint '^    pin: .*$' "    pin: \"$1\""
  input_reference=$1
}

input_case() {
  local set_name=$1 mode=$2 files=5 line expected=$4
  if [ "$mode" = mpi ]; then files=29; fi
  line=$(expected_pass exp1 "$mode" "$files" "$set_name" "$input_candidate" "$input_reference")
  : > "$JOB_BUILDS"
  expect_item "$set_name $mode compare" 0 "$line" JOB_EXCH2="$3" make -s compare \
    INPUT="$set_name" RUNMODE="$mode" REV="$input_candidate"
  expect_accept "$set_name $mode independent reference" test "$(cat "$JOB_BUILDS")" = $'ref\ncand'
  expect_accept "$set_name $mode preparation and input sources" test \
    "$(cat "$item_dir/cache/$input_reference"/*/exp1/"$set_name/$mode"/inputs.log)" = "$expected"
  expect_item "$set_name $mode readback" 0 "$line" make -s compare-result \
    INPUT="$set_name" RUNMODE="$mode" REV="$input_candidate"
}

# The input must be present on both sides, even with a warm reference.
missing_input() {
  local label=$1 revision=$2 missing=$3 at=$4 line
  line="=oracle: ERROR — experiment=exp1 input=Choice runmode=single candidate=$revision pin=$input_reference build=pure files=0 — missing input directory $missing at $at"
  : > "$JOB_BUILDS"
  expect_item "$label" 2 "$line" make -s compare INPUT=Choice REV="$revision"
  expect_item "$label readback" 2 "$line" make -s compare-result INPUT=Choice REV="$revision"
  expect_accept "$label before any build" test ! -s "$JOB_BUILDS"
}

input_pin "$job_absent"
missing_input "only candidate has the input" "$job_alike" input.Choice "$job_absent"
expect_item "missing alternate preparation" 2 "missing input directory input.Choice at $job_absent" \
  make -s oracle-ref INPUT=Choice
expect_accept "missing preparation wrote no verdict" test ! -e "$item_jobs/Choice/single/$job_absent/verdict"
input_pin "$job_alternatives"
missing_input "candidate missing alternate before first build" "$job_absent" input.Choice "$job_absent"
missing_input "candidate missing primary" "$job_missing_main" input "$job_missing_main"
missing_input "file instead of alternate directory" "$job_file" input.Choice "$job_file"
for revision in "$job_excluded" "$job_occupied"; do
  : > "$JOB_BUILDS"
  expect_item "incomplete export or occupied alternate directory $revision" 2 "oracle: ERROR
could not check out the candidate $revision" make -s compare INPUT=Choice REV="$revision"
  expect_accept "refused before either build" test ! -s "$JOB_BUILDS"
done
input_candidate=$job_alike
primary_line=$(expected_pass exp1 single 5 input "$job_alike" "$job_alternatives")
expect_item "primary before alternates" 0 "$primary_line" make -s compare REV="$job_alike"
choice_sources='choice
tr_run.Choice
../input.Choice/data=2.50
../input/data.pkg=package
../input/data.mnc=netcdf'
fill_sources='tr_run.Fill
../input/data=1.25
../input.Fill/data.pkg=alternate
../input/data.mnc=netcdf
../input/data.exch2=single'
primary_sources='../input/data=1.25
../input/data.pkg=package
../input/data.mnc=netcdf
../input/data.exch2=single'
input_case Choice single ordinary "$choice_sources
../input.Choice/data.exch2=ordinary"
input_case Choice mpi override "$choice_sources
../input.Choice/data.exch2.mpi=override"
input_case Fill mpi single "main
$fill_sources"
input_case Fill single single "main
$fill_sources"
input_case Local mpi local "main
tr_run.Local
../input/data=1.25
../input/data.pkg=package
../input/data.mnc=netcdf
../input.Local/data.exch2=local"
input_case Delegate single single "delegate
main
tr_run.Delegate
$primary_sources"
input_case Skip single single "tr_run.Skip
$primary_sources"
input_case Disabled single single "tr_run.Disabled
$primary_sources"
input_case Empty single single "main
tr_run.Empty
$primary_sources"
missing_input "candidate missing alternate with cache" "$job_absent" input.Choice "$job_absent"
expect_item "alternate changes the output" 1 "candidate $job_changed differs from pin $job_alternatives
Eta.0000000010.data  file differs byte-for-byte" JOB_EXCH2=ordinary bash "$hpc" compare exp1 "$job_changed" Choice single
: > "$JOB_BUILDS"
expect_item "alternate cache hit" 0 "=oracle: reference for exp1 input=Choice runmode=single at $job_alternatives is ready" \
  make -s oracle-ref INPUT=Choice
expect_accept "cached alternate preparation did not build" test ! -s "$JOB_BUILDS"
expect_item "alternate preparation left no pin verdict" 2 "no verdict recorded" make -s compare-result REV="$job_alternatives" INPUT=Choice
expect_item "alternate verdict preserved" 0 "$(expected_pass exp1 single 5 Choice "$job_alike" "$job_alternatives")" \
  make -s compare-result INPUT=Choice REV="$job_alike"
expect_item "primary verdict preserved" 0 "$primary_line" make -s compare-result REV="$job_alike"

: > "$JOB_BUILDS.runs"
expect_item "failed candidate preparation" 1 "oracle: FAIL
the candidate build or run failed: prepare_run failed
preparation-stopped" JOB_EXCH2=ordinary bash "$hpc" compare exp1 "$job_fails" Choice single
expect_item "failed reference preparation" 2 "oracle: ERROR
the reference build or run failed: prepare_run failed" make -s compare INPUT=Fail REV="$job_alike"
expect_item "failed alternate readiness" 2 "prepare_run failed" make -s oracle-ref INPUT=Fail
expect_accept "no model after failed script" test ! -s "$JOB_BUILDS.runs"
expect_accept "no cache after failed script" test -z "$(find "$item_dir/cache/$job_alternatives" -name Fail)"
input_pin "$job_plain"
expect_item "primary missing with no cache" 2 "could not check out the candidate $job_no_input" \
  make -s compare REV="$job_no_input"
expect_accept "no reference cached for absent primary" test ! -d "$item_dir/cache/$job_plain"
input_candidate=$job_plain
input_case Fill single single "$fill_sources"

input_pin "$mth_pin"
mth_result=$(expected_pass exp1 mth 4 Patch "$mth_pin" "$mth_pin")
expect_item "threaded pin against itself" 0 "$mth_result" make -s compare INPUT=Patch RUNMODE=mth REV="$mth_pin"
expect_item "threaded reference at that pin" 0 "=oracle: reference for exp1 input=Patch runmode=mth at $mth_pin is ready" \
  make -s oracle-ref INPUT=Patch RUNMODE=mth
expect_item "threaded verdict preserved" 0 "$mth_result" make -s compare-result INPUT=Patch RUNMODE=mth REV="$mth_pin"
expect_item "threaded alternate missing" 2 "input=Patch runmode=mth
missing input.Patch/eedata.mth at $mth_primary" make -s compare INPUT=Patch RUNMODE=mth REV="$mth_primary"

input_pin "$cpl_pin"
cpl_ok="oracle: PASS — experiment=$cpl input=input runmode=coupled candidate=$cpl_pin pin=$cpl_pin build=pure files=16"
job_git config --local mitgcm.mpiNode qn07
expect_item "coupled default" 0 "$cpl_ok" STUB_NODE=qn07 make -s compare EXP="$cpl" REV="$cpl_pin"
expect_item "coupled default reference" 0 "reference for $cpl input=input runmode=coupled at $cpl_pin is ready
project Open MPI $mpi_version" STUB_NODE=qn07 make -s oracle-ref EXP="$cpl"
job_git config --local --unset-all mitgcm.mpiNode
expect_item "coupled explicit readback" 0 "$cpl_ok" make -s compare-result EXP="$cpl" RUNMODE=coupled REV="$cpl_pin"
expect_item "coupled explicit" 0 "$cpl_ok" make -s compare EXP="$cpl" RUNMODE=coupled REV="$cpl_pin"
expect_item "coupled alternate" 0 "oracle: PASS — experiment=$cpl input=icedyn runmode=coupled" \
  make -s compare EXP="$cpl" INPUT=icedyn REV="$cpl_pin"
for cpl_mode in single mpi mth unknown; do
  expect_item "reject $cpl_mode for coupled" 2 "oracle: ERROR — experiment=$cpl input=input runmode=$cpl_mode
$cpl requires coupled mode" make -s compare EXP="$cpl" RUNMODE="$cpl_mode" REV="$cpl_pin"
done
expect_item "reject coupled for ordinary" 2 "oracle: ERROR — experiment=exp1 input=input runmode=coupled
coupled mode requires cpl_aim+ocn" \
  make -s compare EXP=exp1 RUNMODE=coupled REV="$cpl_pin"
rewrite_constraint '^    openmpi_sha256: .*$' '    openmpi_sha256: "broken"'
expect_item "coupled default readback, no deployment" 0 "$cpl_ok" make -s compare-result EXP="$cpl" REV="$cpl_pin"
cd "$fx" || exit 1
