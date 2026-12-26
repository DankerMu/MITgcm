#!/usr/bin/env bash
# scripts/oracle/hpc.sh — drive the oracle on the verification cluster.
#
#   hpc.sh sweep                               submit REV, optionally restricted by EXPS
#   hpc.sh sweep-result                        report the same cases without submission
#   hpc.sh ref [EXP] [INPUT] [RUNMODE]            prepare the pinned reference
#   hpc.sh compare [EXP] [REV] [INPUT] [RUNMODE]  compare REV (default HEAD)
#   hpc.sh result  [EXP] [REV] [INPUT] [RUNMODE]  read only this case's verdict
#
# The model is never built or run on the local machine. Code under test travels
# as commits (git push over SSH into a bare repository on the cluster), so a
# verdict is bound to an exact commit; the harness (job.sh, compare-runs.py) is
# sent from this working tree. Connection settings live in the untracked
# .hpc.env (see .hpc.env.example). bash 3.2 compatible.
#
# The fork is public, so nothing printed here may name the cluster. Every line is
# either fixed text of this script or has been through redact(); the messages of
# ssh, git push and sbatch are dropped, and the step and exit status printed.
#
# The names live in the untracked .hpc.names: one "<kind> <value>" per line, the
# value running to the end of the line, sorted (LC_ALL=C), no duplicates. It is
# the union of every connection so far, since old job logs hold old names. Kinds:
#   alias  MITGCM_HPC_HOST as written in .hpc.env
#   host   login node: HostName from `ssh -G`, `hostname`, `hostname -s`, `hostname -f`
#   user   login user: `id -un`, User from `ssh -G`
#   dir    work directory: as expanded by the cluster's shell, and `pwd -P`
#   node   every node `sinfo` lists, and the same with the domain of the login
#          node's `hostname -f`, if it has one; never the domain alone, since a
#          suffix such as `.local` would match unrelated text
#
# exit 0  PASS or reference ready   exit 1  FAIL   exit 2  unable to run or read
set +x # under `bash -x` the trace would print every name
set -u

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "oracle: not inside a git work tree" >&2
  exit 2
}
constraint() {
  python3 "$ROOT/scripts/guards/constraint.py" --file "$ROOT/constraints.yaml" "$1"
}
die() {
  echo "oracle: $1" >&2
  exit 2
}

mode="${1:-}"
case "$mode" in
  sweep | sweep-result) ;;
  ref) input=${3:-input} runmode=${4-} ;;
  compare | result) input=${4:-input} runmode=${5-} ;;
  *) die "usage: hpc.sh sweep | sweep-result | {ref [EXP] | compare [EXP] [REV] | result [EXP] [REV]} [INPUT] [RUNMODE]" ;;
esac

if [ -f "$ROOT/.hpc.env" ]; then
  # Tried in a subshell first: bash quotes the offending line of a broken file on
  # stderr. The exit status is only that of the last command, so it proves nothing.
  # shellcheck disable=SC1091
  trial=$(. "$ROOT/.hpc.env" 2>&1 > /dev/null)
  [ -z "$trial" ] || die ".hpc.env does not load cleanly"
  # shellcheck disable=SC1091
  . "$ROOT/.hpc.env" > /dev/null 2>&1
fi
host="${MITGCM_HPC_HOST:-}"
dir_template="${MITGCM_HPC_DIR:-}"
[ -n "$host" ] || die "MITGCM_HPC_HOST is not set — copy .hpc.env.example to .hpc.env and fill it in"
[ -n "$dir_template" ] || die "MITGCM_HPC_DIR is not set — copy .hpc.env.example to .hpc.env and fill it in"
partition="${MITGCM_HPC_PARTITION:-}"
cpus="${MITGCM_HPC_CPUS:-8}"
minutes="${MITGCM_HPC_TIME:-30}"
optfile="${MITGCM_HPC_OPTFILE:-linux_amd64_gfortran}"

pin=$(constraint refactor_contract.oracle.pin) || exit 2
if [ "$mode" != sweep-result ]; then
  flags=$(constraint refactor_contract.oracle.genmake_flags) || exit 2
  printf '%s\n' "$flags" | grep -Eq '^[A-Za-z0-9_=. -]*$' ||
    die "refactor_contract.oracle.genmake_flags holds characters outside [A-Za-z0-9_=. -]: \"$flags\""
fi
# Each component is a single directory and a literal word in an SSH command.
check_component() {
  local LC_ALL=C
  case "$1" in ''|.|..|*[!A-Za-z0-9_.+-]*) die "invalid $2 name" ;; esac
}
git -C "$ROOT" cat-file -e "$pin^{commit}" 2>/dev/null ||
  die "oracle pin \"$pin\" is not in this clone — fetch full history"
if [[ $mode = sweep* ]]; then
  [ "$#" -eq 1 ] && [ -z "${EXP-}${INPUT-}${RUNMODE-}" ] || die "sweep takes EXPS, not single-case options"
  [[ $pin =~ ^[0-9a-f]{40}$ ]] || die "invalid sweep settings"
  limits=()
  if [ "$mode" = sweep ]; then
    check_component "$optfile" optfile
    [[ $partition =~ ^[A-Za-z0-9_.,+-]*$ && $flags != *$'\n'* ]] || die "invalid sweep settings"
    parallel=$(constraint refactor_contract.oracle.sweep.max_parallel_jobs 2>/dev/null) || die "cannot read max_parallel_jobs"
    hours=$(constraint refactor_contract.oracle.sweep.max_core_hours 2>/dev/null) || die "cannot read max_core_hours"
    limits=("$cpus" "$parallel" "$hours")
  fi
  plan=$(uv run --offline --no-project -- python "$ROOT/scripts/oracle/sweep.py" plan ${limits[@]+"${limits[@]}"} 2>/dev/null) ||
    die "invalid sweep scope or limits (each task needs at least one minute)"
  read -r sha tasks minutes use_mpi checksum <<< "$plan"
  manifests=${plan#*$'\n'}
  [[ $sha =~ ^[0-9a-f]{40}$ && $tasks =~ ^[1-9][0-9]*$ && $manifests != *"'"* &&
     ( $mode = sweep-result || $minutes =~ ^[1-9][0-9]*$ ) &&
     $use_mpi =~ ^(yes|no)$ && $checksum =~ ^[0-9a-f]{64}$ ]] || die "cannot read sweep plan"
else
  exp="${2:-}"
  if [ -z "$exp" ]; then
    exp=$(constraint refactor_contract.oracle.smoke_experiment) || exit 2
  fi
  if [ "$exp" = cpl_aim+ocn ]; then
    runmode=${runmode:-coupled}
    code=code_cpl
    mpi_mode=coupled
  else
    runmode=${runmode:-single}
    code=code
    mpi_mode=mpi
  fi
  check_component "$exp" experiment
  check_component "$input" input
  check_component "$runmode" "run mode"

  if [ "$mode" = ref ]; then
    sha="$pin"
  else
    sha=$(git -C "$ROOT" rev-parse --verify --quiet --end-of-options "${3:-HEAD}^{commit}") ||
      die "\"${3:-HEAD}\" is not a commit"
  fi
  git -C "$ROOT" cat-file -e "$sha:verification/$exp/$code" 2>/dev/null ||
    die "experiment \"$exp\" has no verification/$exp/$code at $sha"
  use_mpi=no
  [ "$runmode" != "$mpi_mode" ] || use_mpi=yes
fi

# ssh's own messages can hold the resolved address, so no call may show them.
ssh_do() {
  ssh -o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=30 "$host" "$@" 2> /dev/null
}

# remember_names LINES — merge the "<kind> <value>" lines among LINES into $names
# and .hpc.names. The rename keeps a concurrent reader from seeing half a file.
names=""
remember_names() {
  if [ -e "$ROOT/.hpc.names" ]; then
    names=$(printf '%s\n' "$names" | cat - "$ROOT/.hpc.names" 2> /dev/null) || die "cannot read .hpc.names"
  fi
  names=$(printf '%s\n%s\n' "$names" "$1" | LC_ALL=C grep -E '^(alias|host|user|dir|node) .' | LC_ALL=C sort -u)
  names_tmp=$(mktemp "$ROOT/.hpc.names.XXXXXX" 2> /dev/null) || die "cannot create a temporary file for .hpc.names"
  { printf '%s\n' "$names" > "$names_tmp" && mv -f "$names_tmp" "$ROOT/.hpc.names"; } 2> /dev/null || {
    rm -f "$names_tmp"
    die "cannot write .hpc.names"
  }
}

# redact — copy stdin to stdout with every name replaced: one pass, the longest
# name first. The names come from memory, not from .hpc.names, which another
# process may have replaced since.
redactor='
import os, re, sys
label = {b"alias": b"<cluster-host>", b"host": b"<cluster-host>", b"user": b"<cluster-user>",
         b"dir": b"<cluster-dir>", b"node": b"<cluster-node>"}
table = {}
for line in os.fdopen(3, "rb"):
    kind, _, value = line.rstrip(b"\n").partition(b" ")
    table.setdefault(value, label[kind])
pattern = b"|".join(re.escape(value) for value in sorted(table, key=len, reverse=True))
sys.stdout.buffer.write(re.sub(pattern, lambda found: table[found.group()], sys.stdin.buffer.read()))
'
redact() {
  python3 -c "$redactor" 3<<< "$names" 2> /dev/null
}

# ── Connect and collect the names ──────────────────────────────
local_names="alias $host
$(ssh -G "$host" 2> /dev/null | sed -n 's/^hostname /host /p; /^user /p')"
# $USER and friends in MITGCM_HPC_DIR are expanded by the cluster's shell. A
# trailing slash is dropped: the logs hold the path without it.
remote_names=$(ssh_do "dir=\$(echo $dir_template | sed 's:\\(.\\)/*\$:\\1:'); echo \"dir \$dir\"
  phys=\$(cd \"\$dir\" && pwd -P) && echo \"dir \$phys\"
  echo \"host \$(hostname)\"; echo \"host \$(hostname -s)\"; echo \"user \$(id -un)\"
  full=\$(hostname -f); echo \"host \$full\"; domain=\$(echo \"\$full\" | sed 's/^[^.]*//')
  nodes=\$(sinfo -h -N -o %N) && printf '%s\\n' \"\$nodes\" | sed -n \"s/..*/slurm &/p; s/^slurm /node /p; s/..*/&\$domain/p\"")
rc=$?
[ "$rc" -ne 255 ] || die "cannot reach the cluster host over SSH (exit status 255)"
# has_name LINES KIND — LINES hold a non-empty value of KIND.
has_name() {
  printf '%s\n' "$1" | grep "^$2 ." > /dev/null
}
has_name "$local_names" host || die "cannot collect the cluster's names: ssh -G gave no host name"
for kind in dir host user node; do
  has_name "$remote_names" "$kind" || die "cannot collect the cluster's names: no \"$kind\" (exit status $rc)"
done
remote_dir=$(printf '%s\n' "$remote_names" | sed -n 's/^dir //p' | sed -n 1p)
case "$remote_dir" in
  *"'"*) die "invalid cluster directory" ;;
  /*) ;;
  *) die "MITGCM_HPC_DIR must resolve to an absolute path on the cluster" ;;
esac
remember_names "$local_names
$remote_names"

# Run the reader from stdin without installing files. Only a complete JSON
# reply to this request may reach the user. Ignore login banners.
sweep_summary() {
  local request="report-$$-$RANDOM-$RANDOM" reply result lines scope=full
  reply=$(ssh_do "python3 - summary '$remote_dir' '$sha' '$pin' '$checksum' '$request' '$1' '$manifests'" \
    < "$ROOT/scripts/oracle/sweep.py") || die "cannot read sweep results"
  lines=$(python3 "$ROOT/scripts/oracle/sweep.py" receive "$request" 2>/dev/null <<< "${reply##*$'\n'}")
  result=$?
  [[ -n $lines && $result =~ ^[012]$ ]] || die "invalid sweep reply"
  if [ "${EXPS+x}" = x ]; then scope=partial; fi
  printf 'scope: %s experiments=%s\n%s\n' "$scope" "$tasks" "$lines" | redact || die "cannot redact sweep results"
  exit "$result"
}
[ "$mode" != sweep-result ] || sweep_summary ""
if [ "$mode" = sweep ]; then
  display="experiments=$tasks minutes-per-task=$minutes"
else
  item="$exp/$input/$runmode"
  # A requested input set or run mode can itself match a private name.
  display=$(printf '%s\n' "$item" | redact) || die "cannot redact the case"
  IFS=/ read -r show_exp show_input show_mode <<< "$display"
  args="EXP=$show_exp INPUT=$show_input RUNMODE=$show_mode"
  if [ "$mode" = ref ]; then
    jobdir="$remote_dir/references/$item/$pin" record=preparation
    retry="re-run 'make oracle-ref $args'"
    reference="reference for $show_exp input=$show_input runmode=$show_mode at $pin"
  else
    jobdir="$remote_dir/jobs/$item/$sha" record=verdict
    retry="re-check with 'make compare-result $args REV=$sha'"
  fi
fi

finish() {
  data=$(ssh_do "cat '$jobdir/$record' 2>/dev/null")
  rc=$?
  [ "$rc" -ne 255 ] || die "the SSH connection failed while reading the $record; $retry"
  [ "$rc" -eq 0 ] || data=""
  # Earlier oracle-ref jobs stored this message under the pin as if it were
  # a comparison. Their logs repeat the same spurious PASS. Match the stored
  # commit, since the current pin may already have moved.
  if [ "$mode" = result ] && [ "$data" = "PASS"$'\n'"reference for $exp at $sha is ready" ]; then
    data=""
  fi
  status=$(printf '%s\n' "$data" | sed -n 1p)
  detail=$(printf '%s\n' "$data" | sed -n 2p | redact) || die "cannot redact the $record"
  if [ "$mode" = ref ]; then
    [ "$status" != unavailable ] || die "$reference: $detail"
    [ "$data" = "ready"$'\n'"$item/$pin" ] && [ "$1" -eq 0 ] || die "$reference: no valid preparation record; $retry"
    [ "$runmode" != "$mpi_mode" ] || echo "oracle: project Open MPI $version"
    echo "oracle: $reference is ready"
    exit 0
  fi
  if [ "${1:-}" = 2 ] && [ "$status" != ERROR ]; then
    die "NetCDF Fortran preparation error record unavailable"
  fi
  # Old free-form details have neither case fields nor an origin line.
  local fields='(^|[[:space:]])(experiment|input|runmode|candidate|pin|build|files)='
  if [[ $data =~ $fields || $data = *$'\n'*$'\n'* ]]; then
    python3 "$ROOT/scripts/oracle/sweep.py" record "$exp" "$input" "$runmode" "$sha" "$mode" <<< "$data" 2>/dev/null ||
      die "invalid verdict for $display"
  fi
  [ -n "$detail" ] || status=""
  if [ "$mode" = result ] && [ -n "$status" ]; then
    print_log "tail -n 25"
  fi
  case "$status" in
    PASS) echo "oracle: PASS — $detail"; exit 0 ;;
    FAIL) echo "oracle: FAIL — $detail" >&2; exit 1 ;;
    ERROR) echo "oracle: ERROR — $detail" >&2; exit 2 ;;
    *) die "no verdict recorded for $display at $sha; $retry" ;;
  esac
}

# print_log READER — the job log through READER, redacted. A missing log is not
# an error: the verdict decides.
print_log() {
  ssh_do "$1 '$jobdir/slurm.log' 2>/dev/null" | redact
  statuses=("${PIPESTATUS[@]}")
  [ "${statuses[1]}" -eq 0 ] || die "cannot redact the job log"
  [ "${statuses[0]}" -ne 255 ] || echo "oracle: the SSH connection failed while reading the job log" >&2
}

if [ "$mode" = result ]; then
  finish
fi

# Only literal names from this sinfo call are schedulable, not saved names or
# the domain-qualified aliases added for redaction. Some nodes lack MPI.
placement=""
if [ "$use_mpi" = yes ]; then
  # Keep trailing newlines so a second empty value cannot look like one node.
  selected=$(git -C "$ROOT" config --local --no-includes --get-all mitgcm.mpiNode 2>/dev/null && printf .)
  case $? in
    0)
      node=${selected%$'\n.'}
      case "$node" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9._-]*) die "invalid mitgcm.mpiNode" ;; esac
      [[ $'\n'$remote_names$'\n' = *$'\n'"slurm $node"$'\n'* ]] || die "mitgcm.mpiNode not listed by sinfo"
      placement="--nodelist=$node" ;;
    1) ;; # No local setting: Slurm chooses.
    *) die "cannot read mitgcm.mpiNode" ;;
  esac
fi

if [ "$mode" = compare ] && [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
  echo "oracle: note — uncommitted changes are not part of the verified commit ${sha:0:9}"
fi

# ── Send the commits ───────────────────────────────────────────
# The physical path is collected again: on first use the directory is new.
created=$(ssh_do "mkdir -p '$remote_dir/jobs' && { [ -d '$remote_dir/repo.git' ] || { git init --quiet --bare '$remote_dir/repo.git' && echo fresh; }; } && cd '$remote_dir' && phys=\$(pwd -P) && echo \"dir \$phys\"") ||
  die "cannot create the work directory on the cluster (exit status $?)"
remember_names "$created"
if printf '%s\n' "$created" | grep -x fresh > /dev/null; then
  # Seeding from the public origin is far faster than pushing the whole history
  # from this machine. Best effort: the push below sends whatever is missing.
  origin=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)
  case "$origin" in
    https://*)
      echo "oracle: seeding the cluster repository from origin (first use only)"
      ssh_do "git --git-dir='$remote_dir/repo.git' fetch --quiet '$origin' '+refs/heads/*:refs/seed/*'" > /dev/null ||
        echo "oracle: seeding failed (exit status $?); pushing the full history instead"
      ;;
  esac
fi
# One refspec per distinct commit: git rejects two sources for one destination.
refspecs="$pin:refs/oracle/$pin"
if [ "$sha" != "$pin" ]; then
  refspecs="$refspecs $sha:refs/oracle/$sha"
fi
# shellcheck disable=SC2086  # intended: one argument per refspec
git -C "$ROOT" push --quiet "$host:$remote_dir/repo.git" $refspecs > /dev/null 2>&1 ||
  die "git push to the cluster repository failed (exit status $?)"

# ── Send the harness and submit ────────────────────────────────
if [ "$mode" = sweep ]; then
  created=$(ssh_do "cd '$remote_dir' && mkdir -p sweeps && test ! -L sweeps && mktemp -d 'sweeps/$sha.XXXXXXXXXX'") ||
    die "cannot create sweep batch"
  created=${created##*$'\n'}
  [[ $created =~ ^sweeps/$sha\.[a-zA-Z0-9]{10}$ ]] || die "invalid sweep directory"
  jobdir="$remote_dir/$created"
  ssh_do "cat > '$jobdir/sweep.py'" < "$ROOT/scripts/oracle/sweep.py" > /dev/null || die "cannot upload sweep.py"
else
  ssh_do "mkdir -p '$jobdir'" > /dev/null || die "cannot create the job directory on the cluster (exit status $?)"
fi
ssh_do "cat > '$jobdir/job.sh'" < "$ROOT/scripts/oracle/job.sh" > /dev/null ||
  die "cannot upload job.sh (exit status $?)"
ssh_do "cat > '$jobdir/build.sh'" < "$ROOT/scripts/oracle/build.sh" > /dev/null || die "cannot upload build rules"
if [ "$mode" != ref ]; then
  recipe=$(constraint refactor_contract.oracle.hybrid.recipe 2>/dev/null) || die "cannot read hybrid.recipe"
  symbol=$(constraint refactor_contract.oracle.hybrid.entry_symbol 2>/dev/null) || die "cannot read hybrid.entry_symbol"
  root=$(constraint stack.cxx_root 2>/dev/null) || die "cannot read stack.cxx_root"
  src=$(constraint stack.source_layout.cxx_source_dir 2>/dev/null) || die "cannot read C++ directory"
  glue=$(constraint stack.source_layout.fortran_dir 2>/dev/null) || die "cannot read Fortran directory"
  for dir in "$root" "$src" "$glue"; do check_component "$dir" "source directory"; done
  extensions=""
  for key in stack.cxx_source_extensions stack.source_layout.{fortran_sources,fortran_headers}; do
    list=$(constraint "$key" 2>/dev/null) || die "cannot read $key"
    [ -n "$list" ] || die "empty $key"
    extensions="${extensions:+$extensions|}${list//$'\n'/|}"
  done
  settings="$recipe $symbol $root/$src $root/$glue $extensions"
  # shellcheck source=scripts/oracle/build.sh
  . "$ROOT/scripts/oracle/build.sh" || die "cannot load build rules"
  if [[ $settings = *$'\n'* ]] || ! hybrid_settings <<< "$settings"; then die "invalid hybrid settings"; fi
  ssh_do "cat > '$jobdir/hybrid.pin'" > /dev/null <<< "$settings" || die "cannot upload hybrid settings"
fi
nc_version=$(constraint refactor_contract.oracle.netcdf_fortran.version) || exit 2
nc_dev=$(constraint refactor_contract.oracle.netcdf_fortran.libnetcdff_dev_sha256) || exit 2
nc_lib=$(constraint refactor_contract.oracle.netcdf_fortran.libnetcdff7_sha256) || exit 2
ssh_do "cat > '$jobdir/netcdf-fortran.py'" < "$ROOT/scripts/oracle/netcdf-fortran.py" > /dev/null ||
  die "cannot upload the NetCDF Fortran installer"
# SSH or shell startup can return the same status as job.sh. Require this
# invocation to acknowledge preparation or publication before using its result.
nc_request="netcdf-$$-$RANDOM-$RANDOM"
if [ "$mode" = sweep ]; then
  job="'$jobdir/job.sh' '$remote_dir' '$jobdir' '$pin' '$sha' '$optfile' '$cpus' sweep '$flags'"
  # A batch has no single verdict to publish on preflight failure.
  prepare="install=\$(python3 '$jobdir/netcdf-fortran.py' prepare '$remote_dir') &&
    printf '%s\\n' \"\$install\" | grep -Eq '^[^ ]+ [0-9a-f]{64}$' && echo '$nc_request ready'"
else
  job="'$jobdir/job.sh' '$remote_dir' '$exp' '$pin' '$sha' '$optfile' '$cpus' '$mode' '$flags' '$input' '$runmode'"
  prepare="NC_REQUEST=$nc_request bash $job prepare-netcdf"
fi
nc_reply=$(printf '%s %s %s\n' "$nc_version" "$nc_dev" "$nc_lib" |
  ssh_do "cd '$remote_dir' && cat > '$jobdir/netcdf-fortran.pin' && $prepare")
case "$?:${nc_reply##*$'\n'}" in
  "0:$nc_request ready") ;;
  "2:$nc_request published")
    [ "$mode" != sweep ] || die "sweep preparation failed"
    finish 2 ;;
  *) die "cannot prepare NetCDF Fortran on the login node" ;;
esac
if [ "$use_mpi" = yes ]; then
  version=$(constraint refactor_contract.oracle.openmpi_version) || exit 2
  digest=$(constraint refactor_contract.oracle.openmpi_sha256) || exit 2
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $digest =~ ^[0-9a-f]{64}$ ]] || die "invalid Open MPI pin"
  ssh_do "cat > '$jobdir/openmpi.py' && echo '$version $digest' > '$jobdir/openmpi.pin'" \
    < "$ROOT/scripts/oracle/openmpi.py" > /dev/null || die "cannot upload Open MPI installer"
  # Compute nodes have no download requirement. Only send a missing or bad source.
  if ! ssh_do "python3 '$jobdir/openmpi.py' check '$remote_dir'" > /dev/null; then
    url="https://download.open-mpi.org/release/open-mpi/v${version%.*}/openmpi-$version.tar.bz2"
    curl -qfsSL --proto '=https' "$url" 2>/dev/null |
      ssh_do "python3 '$jobdir/openmpi.py' receive '$remote_dir'" > /dev/null
    statuses=("${PIPESTATUS[@]}")
    [ "${statuses[*]}" = "0 0" ] || die "cannot stage Open MPI (download, transfer or checksum failure)"
  fi
fi
if [ "$mode" != ref ]; then
  ssh_do "cat > '$jobdir/compare-runs.py'" < "$ROOT/scripts/oracle/compare-runs.py" > /dev/null ||
    die "cannot upload compare-runs.py (exit status $?)"
fi

echo "oracle: submitting $mode for $display at ${sha:0:9} (pin ${pin:0:9}) and waiting for the job"
# Submitted from the work directory: the site only accepts jobs whose working
# directory is on the scratch file system. sbatch --wait returns the job's exit,
# so only a missing job-number line means the submission itself was rejected.
# That line is streamed: it must reach the user even if the connection drops.
# -a: a banner that is not UTF-8 must not make grep treat the output as binary.
options="--wait --job-name=mitgcm-oracle ${partition:+--partition=$partition} $placement --ntasks=1 --cpus-per-task=$cpus --time=$minutes"
if [ "$mode" = sweep ]; then
  # Requeuing resets Slurm's task time limit and could exceed the sweep budget.
  options="$options --array=0-$((tasks - 1))%$parallel --no-requeue --output='$jobdir/%a.log'"
  ssh_do "cd '$remote_dir' && python3 '$jobdir/sweep.py' submit '$sha' '$checksum' $options $job" <<< "$manifests"
elif [ "$mode" = compare ]; then
  ssh_do "cd '$remote_dir' && python3 - compare '$sha' '$exp' '$input' '$runmode' $options --output='$jobdir/slurm.log' $job" \
    < "$ROOT/scripts/oracle/sweep.py"
else
  ssh_do "cd '$remote_dir' && rm -f '$jobdir/$record' '$jobdir/slurm.log' && sbatch $options --output='$jobdir/slurm.log' $job"
fi |
  LC_ALL=C grep --line-buffered -aoE '^Submitted batch job [0-9]+'
statuses=("${PIPESTATUS[@]}")
if [ "${statuses[0]}" -eq 255 ]; then
  [ "$mode" != sweep ] || die "SSH connection dropped. Check the array job before retrying"
  die "the SSH connection dropped while waiting; the job keeps running — $retry"
fi
[ "${statuses[1]}" -eq 0 ] || die "submission failed (exit status ${statuses[0]})"
[ "$mode" != sweep ] || sweep_summary "$created"
[ "$mode" != ref ] || finish "${statuses[0]}" # a build log may itself contain verdict words
print_log cat
finish
