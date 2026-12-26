#!/bin/bash
# scripts/oracle/job.sh — hpc.sh calls prepare-netcdf on the login node,
# then submits the build and run to a compute node via Slurm.
#
# usage: job.sh DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS INPUT RUNMODE [prepare-netcdf]
#        job.sh DIR BATCH PIN CAND OPTFILE NJOBS sweep GENMAKE_FLAGS
#   BATCH    absolute submission directory under DIR. Contains the same tools
#            and pins as a single job, plus SLURM_ARRAY_TASK_ID.tsv per task
#            (zero-based). One experiment, tab-separated EXP INPUT RUNMODE,
#            grouped by mode as in sweep-list, without a header.
#   DIR      oracle work directory on the cluster (layout below)
#   EXP      experiment name under verification/
#   PIN      oracle pin: the commit whose pure-Fortran build is the reference
#   CAND     candidate commit (ignored for ref)
#   OPTFILE  file name under tools/build_options/
#   NJOBS    parallel make jobs
#   MODE     ref (build and run the reference) | compare (also the candidate)
#   GENMAKE_FLAGS  optional genmake2 options from refactor_contract.oracle.genmake_flags
#   INPUT RUNMODE  input or the suffix of input.NAME, and run mode from hpc.sh
#
# Each role builds and runs in its own checkout, as in verification/testreport.
# Cached references require the original compiler and CPU.
#
# Layout of DIR. Jobs that run at the same time share repo.git, which they only
# read, and the cache, where an entry is either complete or absent.
#   repo.git                   bare repository
#   src/job.XXXXXX/{ref,cand}  checkouts of one job, removed when it exits; no ref
#                              when the reference comes from the cache
#   cache/PIN/ID/fingerprint   what these outputs are valid for; ID is its checksum
#   cache/PIN/ID/EXP/INPUT/RUNMODE/   the reference's run directory without its
#                              symlinks (inputs). An entry being written is a
#                              sibling named .tmp.XXXXXX, not a run mode.
#   jobs/EXP/INPUT/RUNMODE/CAND/      harness, slurm.log and verdict (see hpc.sh)
#   references/EXP/INPUT/RUNMODE/PIN/ harness, slurm.log and preparation
set -u

nc_action=check batch=""
if [ "$#" -eq 8 ] && [ "$7" = sweep ]; then
  batch=$2
elif [ "$#" -eq 11 ] && [ "${11}" = prepare-netcdf ]; then
  nc_action=prepare
elif [ "$#" -ne 10 ]; then
  echo "usage: job.sh DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS INPUT RUNMODE" >&2
  exit 2
fi
DIR=$1 EXP=$2 PIN=$3 CAND=$4 OPTFILE=$5 NJOBS=$6 MODE=$7 GENMAKE_FLAGS=$8
select_item() {
  ITEM="$EXP/$INPUT/$RUNMODE" mpi_nsx=""
  # Only the ocean uses four blank tiles. The atmosphere needs all 48.
  if [ "$ITEM" = adjustment.cs-32x32x1/nlfs/mpi ]; then mpi_nsx=12; fi
  build_group="$RUNMODE/$mpi_nsx"
  identity="experiment=$EXP input=$INPUT runmode=$RUNMODE"
  case "$MODE" in
    ref) JOBDIR="$DIR/references/$ITEM/$PIN" record=preparation ;;
    compare) JOBDIR="$DIR/jobs/$ITEM/$CAND" record=verdict; identity="$identity candidate=$CAND" ;;
    *) echo "oracle: unknown mode \"$MODE\"" >&2; exit 2 ;;
  esac
}

# Publish the verdict and its origin in one rename. Single-case readers
# still consume just the first two lines. Preparation has no job origin.
publish() {
  printf '%s\n' "$@" > "$JOBDIR/$record.$$" && mv -f "$JOBDIR/$record.$$" "$JOBDIR/$record" || exit 2
}
files=0 # no comparison attempted yet
verdict() {
  local detail="$identity pin=$PIN${build_kind:+ build=$build_kind} files=$files — $2" origin="" digest
  # A task can finish before sbatch returns its receipt. The batch name
  # disambiguates reused job numbers. Verify the receipt at readback.
  if [ -n "$batch" ]; then
    [[ ${SLURM_ARRAY_JOB_ID-} =~ ^([1-9][0-9]*)?$ ]] || exit 2
    origin="sweep ${batch##*/} ${SLURM_ARRAY_JOB_ID:+${SLURM_ARRAY_JOB_ID}_}$SLURM_ARRAY_TASK_ID"
  elif [ "$nc_action" != prepare ] && [ -n "${SLURM_JOB_ID-}" ]; then
    [[ $SLURM_JOB_ID =~ ^[1-9][0-9]*$ ]] || exit 2
    origin="compare $SLURM_JOB_ID"
  fi
  if [ -n "$origin" ]; then
    digest=$(printf '%s\n' "$1" "$detail" "$origin" |
      python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())') || exit 2
  fi
  publish "$1" "$detail" ${origin:+"$digest $origin"}
  echo "oracle: $1 — $detail"
}

# give_up DETAIL — end without a judgment of the candidate.
give_up() {
  # A successful preflight leaves prior results intact until submission.
  if [ "$nc_action" = prepare ]; then
    rm -f "$JOBDIR/$record" "$JOBDIR/slurm.log" || exit 1
  fi
  if [ "$MODE" = ref ]; then
    publish unavailable "$1"
  else
    verdict ERROR "$1"
  fi
  [ "$nc_action" != prepare ] || echo "${NC_REQUEST:-} published"
  exit 2
}

# cleanup — remove what this job made with mktemp, and nothing else. A failure is
# only reported: the verdict stands.
work="" partial=""
cleanup() {
  trap '' TERM INT HUP # a second signal must not stop the removal half way
  case "$partial" in
    "$DIR"/cache/*/.tmp.?*) rm -rf "$partial" || echo "oracle: could not remove $partial" >&2 ;;
  esac
  clear_work
}

clear_work() {
  case "$work" in
    "$DIR"/src/job.?*)
      rm -rf "$work" && echo "oracle: removed the checkouts of this job" ||
        echo "oracle: could not remove $work" >&2
      ;;
  esac
}
# With a handler of its own, a signal waits for the running build or model to
# end; with EXIT alone, bash would delete the checkout under it.
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

mth_stack=400M # Upstream worker stack recommendation after a SIGSEGV in tutorial_plume_on_slope.

# fingerprint — what a cached reference is valid for.
fingerprint() {
  gfortran --version | head -1
  uname -m
  lscpu | sed -n 's/^Model name:[[:space:]]*//p' | head -1
  git --git-dir="$DIR/repo.git" show "$PIN:tools/build_options/$OPTFILE" | sha1sum
  statuses=("${PIPESTATUS[@]}") # unread, every optfile would have the same checksum
  [ "${statuses[0]}" -eq 0 ] || return 1
  echo "genmake2 flags: $GENMAKE_FLAGS"
  echo "genmake2: reject disabled packages" # cached outputs from unchecked builds are not evidence
  echo "NetCDF Fortran: $nc_version $nc_key"
  echo "prepare_run: check exit status" # an older cache could follow failed preparation
  echo "run mode: $RUNMODE"
  case "$RUNMODE" in single|mpi) echo "NetCDF statistics: unselected regions undefined" ;; esac
  if [ -n "$mpi_nsx" ]; then echo "MPI layout: nSx=$mpi_nsx"; fi
  if [ "$RUNMODE" = mpi ] || [ "$RUNMODE" = coupled ]; then
    echo "project Open MPI: $mpi_key"
    echo "MPI version: $mpi_version"
    echo "MPI wrappers: project settings" # earlier builds could inherit site compiler and link flags
    echo "MPI streams: per rank" # cached merged streams cannot be split after the fact
    if [ "$RUNMODE" = mpi ]; then echo "MNC directories: rank order"; fi
  elif [ "$RUNMODE" = mth ]; then
    echo "OMP_STACKSIZE=$mth_stack"
    echo "LSR messages: thread order" # Old references captured concurrent writes in arrival order.
  fi
}

# testreport reads the fixed-form integer assignments. Check both revisions
# before building either, even when a cached reference needs no checkout.
mpi_ranks() (
  set -o pipefail
  git --git-dir="$DIR/repo.git" show "$1:verification/$EXP/code/SIZE.h_mpi" | awk '
    /^     &[[:blank:]]*nP[xy][[:blank:]]*=/ {
      axis = ($0 ~ /nPx/) ? "x" : "y"
      sub(/^[^=]*=[[:blank:]]*/, "")
      if ($0 !~ /^[0-9]+[[:blank:]]*,[[:blank:]]*$/ || ++seen[axis] != 1) exit 1
      n[axis] = $0 + 0
    }
    END {
      ranks = n["x"] * n["y"]
      if (ranks < 1 || ranks > 2147483647) exit 1 # mpirun takes a positive signed int
      printf "%d\n", ranks
    }'
)

# Check exact Git paths even on a case-insensitive filesystem and cache hits.
# testreport requires the main eedata.mth even when the alternate supplies its own.
check_inputs() {
  local dir mode
  for dir in "${input_dirs[@]}"; do
    [ "$(git --git-dir="$DIR/repo.git" cat-file -t "$1:verification/$EXP/$dir" 2>/dev/null)" = tree ] ||
      give_up "missing input directory $dir at $1"
    if [ "$RUNMODE" = mth ]; then
      mode=$(git --git-dir="$DIR/repo.git" ls-tree "$1" -- "verification/$EXP/$dir/eedata.mth") &&
        [[ $mode = 100???\ blob\ * ]] || give_up "missing $dir/eedata.mth at $1"
    fi
  done
}

# As in testreport, nTx and nTy each occupy their own line. Require both
# positive integer settings so OpenMP never guesses a team size.
thread_count() {
  LC_ALL=C awk '
    {
      line = tolower($0)
      sub(/!.*/, "", line)
      if (line !~ /^[[:space:]]*nt[xy][[:space:]]*=/) next
      axis = (line ~ /ntx/) ? "x" : "y"
      sub(/^[^=]*=[[:space:]]*/, "", line)
      if (line !~ /^[0-9]+[[:space:]]*,?[[:space:]]*$/ || ++seen[axis] != 1) exit 1
      n[axis] = line + 0
    }
    END {
      threads = n["x"] * n["y"]
      if (threads < 1 || threads > 2147483647) exit 1 # OpenMP team size must fit a signed int
      printf "%d\n", threads
    }' "$1"
}

# prepare_run can link any sibling input, even in a different experiment.
# Compare the actual exported tree with its original contents, and re-export
# only changed input directories. Never descend through a replaced symlink.
input_changes() {
  python3 - "$@" <<'PY'
import hashlib, json, os, pathlib, shutil, sys

def state(p):
    if p.is_symlink():
        return os.readlink(p)
    if p.is_dir():
        return {c.name: state(c) for c in p.iterdir()}
    if p.is_file():
        return [p.stat().st_mode, hashlib.sha256(p.read_bytes()).hexdigest()]
    return False

src = pathlib.Path(sys.argv[1])
tree = src / "verification"
if src.is_symlink() or tree.is_symlink() or any(e.is_symlink() for e in tree.iterdir()):
    sys.exit("unexpected link above input directories")
now = {str(p.relative_to(src)): state(p) for e in tree.iterdir() if e.is_dir()
       for p in e.iterdir() if p.name.startswith("input")}
if len(sys.argv) == 2:
    print(json.dumps(now))
else:
    old = json.loads(pathlib.Path(sys.argv[2]).read_text())
    for name in old.keys() | now.keys():
        if old.get(name) == now.get(name):
            continue
        if name in now:
            p = src / name
            if p.is_symlink() or not p.is_dir():
                p.unlink()
            else:
                shutil.rmtree(p)
        if name in old:
            sys.stdout.buffer.write(os.fsencode(name) + b"\0")
PY
}

# export_tree DEST SHA [PATH...] — validate the exported inputs too. A tracked
# eedata.mth can be absent from the archive due to export-ignore.
export_tree() {
  local src=$1 rev=$2 dir file statuses
  shift 2
  if [ ! -d "$src" ] || [ "$#" -gt 0 ]; then
    mkdir -p "$src" || return 1
    # -m: with commit times, a node whose clock is behind would see future sources.
    git --literal-pathspecs --git-dir="$DIR/repo.git" archive "$rev" -- "$@" | tar -xmf - -C "$src"
    statuses=("${PIPESTATUS[@]}") # both: BSD tar accepts the empty input of a failed git
    [ "${statuses[*]}" = "0 0" ] || return 1
    if [ -n "$batch" ] && [ "$#" -eq 0 ]; then input_changes "$src" > "$src.inputs" || return 1; fi
  fi
  if [ "$RUNMODE" = mth ]; then
    for dir in "${input_dirs[@]}"; do
      file="$src/verification/$EXP/$dir/eedata.mth"
      [ -f "$file" ] && [ -r "$file" ] && [ ! -L "$file" ] || give_up "missing $dir/eedata.mth at $rev"
    done
    thread_count "$src/verification/$EXP/${input_dirs[0]}/eedata.mth" > /dev/null ||
      give_up "invalid ${input_dirs[0]}/eedata.mth at $rev"
  fi
}

# checkout ROLE SHA — export the tree of SHA to $work/ROLE.
checkout() {
  local src="$work/$1"
  local exp_dir="$src/verification/$EXP" part dir paths=()
  if [ -d "$src" ]; then
    input_changes "$src" "$src.inputs" > "$src.paths" || return 1
    while IFS= read -r -d '' dir; do paths+=("$dir"); done < "$src.paths"
    export_tree "$src" "$2" ${paths[@]+"${paths[@]}"} || return 1
    # An interrupted coupled run may have left rank directories behind.
    if [ "$RUNMODE" = coupled ]; then rm -rf "$exp_dir"/rank_{0,1,2} || return 1; fi
  elif ! export_tree "$src" "$2"; then
    rm -rf "$src"
    return 1
  fi
  for part in "${parts[@]}"; do
    if [ ! -d "$exp_dir/code$part" ] || [ ! -d "$exp_dir/input$part" ]; then
      echo "oracle: experiment \"$EXP\" has no code$part/ and input$part/ directory at $2" >&2
      return 1
    fi
  done
  for dir in "${input_dirs[@]}"; do
    [ -d "$exp_dir/$dir" ] || { echo "oracle: missing exported directory $dir" >&2; return 1; }
  done
  if [ "$INPUT" != input ] || [ "$RUNMODE" = coupled ]; then
    mkdir "$src/$run_path" || return 1
  fi
}

# launch_mpi RANKS EXP_DIR RUN — MPI forwards worker writes in arrival order. Capture both descriptors before
# exec, separately from the launcher and the model's own STDOUT/STDERR files.
launch_mpi() (
  mkdir mpi-streams || { echo "oracle: cannot create mpi-streams" >&2; return 1; }
  local wrapper ranks=$1 run=$3 part
  wrapper='
    rank=${OMPI_COMM_WORLD_RANK-}
    case "$rank" in ""|*[!0-9]*|0?*) echo "oracle: invalid MPI rank" >&2; exit 1 ;; esac
    [ "$rank" -lt "$1" ] || { echo "oracle: MPI rank out of range" >&2; exit 1; }
    dir="$2/mpi-streams/$rank"
    mkdir "$dir" || exit 1
    set -C
    exec "$3" > "$dir/output.txt" 2> "$dir/stderr.txt"
  '
  if [ "$RUNMODE" = coupled ]; then
    # SETDIR uses rank_0, rank_1 and rank_2 relative to the experiment.
    cd "$2" || exit 1
    set --
    for part in "${parts[@]}"; do
      if [ "$#" -gt 0 ]; then set -- "$@" :; fi
      set -- "$@" -np 1 /bin/sh -c "$wrapper" mitgcm-rank "$ranks" "$run" "./build$part/mitgcmuv"
    done
  else
    set -- -np "$ranks" /bin/sh -c "$wrapper" mitgcm-rank "$ranks" "$run" ../build/mitgcmuv
  fi
  # dome uses twelve processes on an eight-core allocation.
  "$MPI_HOME/bin/mpirun" --oversubscribe "$@"
)

# check_packages LOG — genmake2 can remove several requested packages and
# still exit zero. Return their names on a single line for the stored record.
check_packages() {
  local disabled
  if [ ! -f "$1" ] || [ -L "$1" ] || [ ! -s "$1" ] ||
    ! disabled=$(LC_ALL=C awk -F '"' '
      /^[[:space:]]*Due to this failure, the "[^"]+" package is now DISABLED[.][[:space:]]*$/ {
        printf "%s%s", separator, $2
        separator = ", "
      }' "$1"); then
    echo "cannot read genmake.out"
    return 2 # No safe log to print on recipe failure.
  fi
  if [ -n "$disabled" ]; then
    echo "genmake2 disabled packages: $disabled"
    return 1
  fi
}

# genmake2 uses DEFINES in the .F -> .f (or .for) recipe. Restrict each
# rule to its own compilation units, including in the hybrid build.
output_rules() (
  set -C # An earlier prepare_run must not redirect a later build through a link.
  [[ $1 != *[[:space:]]* ]] || return 1 # MAKEFILES is a whitespace-delimited list.
  if [ "$RUNMODE" != mth ]; then mnc_rules "$1"; return; fi
  # Both LSR solvers decide convergence from global maxima (flex uses global
  # residuals or zero). Only their two collective calls can use a barrier.
  cat > "$1.mk" <<'MAKE' || return 1
seaice_lsr.f seaice_lsr.for lsr.f lsr.for: DEFINES += -DLSR_EMIT=mth_$(basename $@) -include '$(basename $(MAKEFILES)).inc'
MAKE
  cat > "$1.inc" <<'FORTRAN'
      SUBROUTINE LSR_EMIT(msg, unit, sq, myThid)
      USE omp_lib
      IMPLICIT NONE
      CHARACTER*(*) msg, sq
      INTEGER unit, myThid, turn
      DO turn = 0, OMP_GET_NUM_THREADS()-1
       IF (OMP_GET_THREAD_NUM().EQ.turn)
     &  CALL PRINT_MESSAGE(msg, unit, sq, myThid)
C$OMP BARRIER
      ENDDO
      END
#define PRINT_MESSAGE LSR_EMIT
FORTRAN
)

# Make silently ignores missing MAKEFILES. Check the actual preprocessed
# units, including builds with the entire warning block compiled out.
check_lsr() {
  local stem src
  for stem in seaice_lsr lsr; do
    [ -f "$1/$stem.F" ] || continue
    src="$1/$stem.f"
    [ ! -f "$1/$stem.for" ] || src="$1/$stem.for"
    awk -v fn="mth_$stem" '
      { gsub(/[[:space:]]/, ""); $0=tolower($0) }
      /^if/ { collective=($0=="if(doiterate4u.or.doiterate4v)then") }
      /^endif/ { collective=0 }
      index($0,"subroutine" fn "(")==1 { wrapper++ }
      index($0,"call" fn "(") { calls++; if (!collective) bad=1 }
      index($0,"callprint_message(") { delegates++ }
      END { exit !(wrapper==1 && delegates==1 && !bad && (calls==0 || calls==2)) }
    ' "$src" || return 1
  done
}

# build_component ROLE BUILD — check each generator log before make depend.
# shellcheck disable=SC2086  # intended: GENMAKE_FLAGS is a list of options
build_component() {
  local build=$2 mods=-mods=../code flags="$GENMAKE_FLAGS" driver="" units=$2 order=MNC
  select_driver "$1" "$build" || return 1
  if [ "$RUNMODE" = mpi ]; then
    mpi_mods "$1" || { build_problem="cannot prepare MPI layout"; return 1; }
    mods="-mods=../mpi-mods ../code" flags="-mpi $flags"
  elif [ "$RUNMODE" = mth ]; then
    order=LSR flags="-omp $flags"
  fi
  if [ "$RUNMODE" != coupled ]; then
    local -x MAKEFILES="$1.mk"
    output_rules "$1" || { build_problem="cannot prepare $order rules"; return 1; }
  fi
  if [ "$RUNMODE" = coupled ] && { [ ! -f "$build/genmake_local" ] || [ ! -s "$build/genmake_local" ] ||
      [ ! -r "$build/genmake_local" ]; }; then
    build_problem="missing or unreadable genmake_local"
    return 1
  fi
  (
    cd "$build" || exit 1
    if [ "$RUNMODE" = coupled ]; then
      mods="" # genmake_local supplies MODS and the coupler clears STANDARDDIRS.
      flags="-mpi $flags"
    fi
    set -- ${mods:+"$mods"} "-of=../../../tools/build_options/$OPTFILE" $flags
    if [ -n "$driver" ]; then exec "$driver" "$@"; fi
    # genmake2 deletes and recreates its own genmake.log during startup.
    ../../../tools/genmake2 "$@" > genmake.out 2>&1
  )
  local genmake_status=$?
  if [ -n "$driver" ]; then
    check_hybrid "$build" "$genmake_status" || return 1
  elif ! build_problem=$(check_packages "$build/genmake.out") || [ "$genmake_status" -ne 0 ] || ! (
    cd "$build" &&
      make depend > depend.log 2>&1 &&
      make "-j$NJOBS" > make.log 2>&1
  ); then
    echo "oracle: build failed in $build" >&2
    if [ -n "$build_problem" ]; then
      echo "  $build_problem" >&2
      # genmake2 keeps the failed NetCDF link probe in its own log.
      sed -n '/^==> try again with added .*netcdff/,/set HAVE_NETCDF=/p' "$build/genmake.log" \
        2>/dev/null | tail -n 12 | sed 's/^/  /' >&2
    else
      tail -n 15 "$build/genmake.out" "$build/make.log" 2>/dev/null | sed 's/^/  /' >&2
    fi
    return 1
  fi
  check_output_rules "$units" || return 1
  if nm --defined-only "$build/mitgcmuv" 2>/dev/null | awk '
    $NF == "mnc_init_" { mnc = 1 }
    $NF == "nf_create_" { netcdf = 1 }
    END { exit !(mnc && netcdf) }'; then
    echo "oracle: ${1##*/} mnc compiled and linked with static NetCDF Fortran $nc_version"
  fi
}

prepare_inputs() (
  local dir f name
  cd "$1" || exit 1
  shopt -s nullglob # an input directory need not have any visible files
  if [ "$RUNMODE" = mpi ]; then
    for f in "../${input_dirs[0]}"/*.mpi; do
      [ -f "$f" ] || continue
      name=${f##*/}
      ln -s "$f" "./${name%.mpi}" || exit 1
    done
  elif [ "$RUNMODE" = mth ]; then
    ln -s "../${input_dirs[0]}/eedata.mth" eedata || exit 1
  fi
  # As in testreport's linkdata, later directories only fill gaps.
  # prepare_run is selected by this same precedence, including a no-op.
  for dir in "${input_dirs[@]}"; do
    [ "${dir%%.*}" = "input$2" ] || continue
    for f in "../$dir"/*; do
      name=${f##*/}
      if [ ! -d "$f" ] && [ ! -r "./$name" ]; then
        ln -s "$f" "./$name" || exit 1
      fi
    done
  done
  if [ -x ./prepare_run ]; then
    ./prepare_run > prepare_run.log 2>&1 || exit 2
  fi
)

# Per-layout, per-role marker outside the checkout. A failed build applies to
# every remaining input in this group, but a run failure belongs to one case.
build_once() {
  local state="$1.build" exp_dir="$1/verification/$EXP" part
  if [ -f "$state" ]; then
    IFS= read -r build_problem < "$state" || return 1
    [ "$build_problem" = "built $id" ] || return 1
    build_problem=""
    return 0
  fi
  : > "$state" || return 1
  for part in "${parts[@]}"; do
    build_component "$1" "$exp_dir/build$part" || {
      if [ -n "$part" ]; then build_problem="${part#_}: ${build_problem:-build failed}"; fi
      printf '%s\n' "$build_problem" > "$state"
      return 1
    }
  done
  echo "built $id" > "$state"
}

# build_and_run SRC RANKS — parts are in MPI rank order for the coupled case.
build_and_run() {
  local exp_dir="$1/verification/$EXP" run="$1/$run_path" ranks=$2 rank target f name
  build_once "$1" || return 1
  for rank in "${!parts[@]}"; do
    target="$run"
    if [ "$RUNMODE" = coupled ]; then
      target="$exp_dir/rank_$rank"
      mkdir "$target" || return 1
    fi
    prepare_inputs "$target" "${parts[rank]}" || {
      if [ "$?" -eq 2 ]; then
        build_problem="prepare_run failed"
        if [ -n "${parts[rank]}" ]; then build_problem="${parts[rank]#_}: $build_problem"; fi
        echo "oracle: $build_problem in $target" >&2
        tail -n 10 "$target/prepare_run.log" 2>/dev/null | sed 's/^/  /' >&2
      fi
      return 1
    }
  done
  (
    cd "$run" || exit 1
    if [ "$RUNMODE" = mth ]; then
      # Check the link after preparation and use the file the model will read.
      f="../${input_dirs[0]}/eedata.mth"
      if [ "$(readlink eedata)" != "$f" ] || [ ! -f "$f" ] || [ -L "$f" ] ||
          ! OMP_NUM_THREADS=$(thread_count eedata); then
        echo "oracle: unexpected eedata for mth" >&2
        exit 1
      fi
      export OMP_NUM_THREADS
      export OMP_STACKSIZE="$mth_stack"
      echo "oracle: ${1##*/} mth OMP_NUM_THREADS=$OMP_NUM_THREADS OMP_STACKSIZE=$OMP_STACKSIZE"
    fi
    ulimit -s unlimited 2>/dev/null
    if [ "$RUNMODE" = mpi ] || [ "$RUNMODE" = coupled ]; then
      launch_mpi "$ranks" "$exp_dir" "$run"
    else
      ../build/mitgcmuv
    fi > output.txt 2> stderr.txt
    rc=$?
    if [ "$rc" -ne 0 ]; then echo "oracle: $RUNMODE exit $rc" >&2; exit 1; fi
    for ((rank=0; rank<ranks; rank++)); do
      name=output.txt
      if [ "$RUNMODE" = mpi ] || [ "$RUNMODE" = coupled ]; then
        for f in mpi-streams/"$rank"/{output,stderr}.txt; do
          if [ -L mpi-streams ] || [ -L "mpi-streams/$rank" ] || [ -L "$f" ] || [ ! -f "$f" ]; then
            echo "oracle: invalid MPI capture $f" >&2
            exit 1
          fi
        done
        if [ "$RUNMODE" = coupled ]; then
          # Collect only the three output trees, never the builds or inputs.
          target="$exp_dir/rank_$rank"
          [ -d "$target" ] && [ ! -L "$target" ] && mv "$target" . ||
            { echo "oracle: invalid rank_$rank directory" >&2; exit 1; }
          [ "$rank" -ne 0 ] || continue # the coupler ends at the shared barrier
          name="rank_$rank/STDOUT.0000"
        else
          printf -v name 'STDOUT.%04d' "$rank"
        fi
      fi
      if [ ! -f "$name" ] || [ -L "$name" ] || ! grep -Fq 'PROGRAM MAIN: Execution ended Normally' "$name"; then
        echo "oracle: no normal end in $name" >&2
        exit 1
      fi
    done
  ) || {
    echo "oracle: run did not end normally in $run; last lines of output.txt and stderr.txt:" >&2
    tail -n 10 "$run/output.txt" "$run/stderr.txt" 2>/dev/null | sed 's/^/  /' >&2
    return 1
  }
  local nc_count
  nc_count=$(find "$run" -mindepth 2 -type f -name '*.nc' -print | wc -l)
  echo "oracle: ${1##*/} nested NetCDF outputs: $nc_count"
}

# store RUN — copy the run directory RUN, subdirectories included since the
# comparator must see them, to the cache entry. If another job was first, the rename
# fails and its entry is used; mv would move this copy into that entry instead.
store() {
  mkdir -p "${entry%/*}" && partial=$(mktemp -d "${entry%/*}/.tmp.XXXXXX") ||
    give_up "could not create a temporary cache entry"
  cp -RP "$1/." "$partial/" && find "$partial" -type l -exec rm -f {} + ||
    give_up "could not copy the reference output to the cache"
  printf '%s\n' "$want" > "$DIR/cache/$PIN/$id/fingerprint" ||
    give_up "could not write the fingerprint to the cache"
  if python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$partial" "$entry" 2> /dev/null; then
    partial=""
  elif [ ! -d "$entry" ]; then
    give_up "could not move the reference output into its cache entry"
  fi
}

new_work() {
  mkdir -p "$DIR/src" && work=$(mktemp -d "$DIR/src/job.XXXXXX")
}

run_item() {
  local harness="${batch:-$JOBDIR}" build_kind="" recipe entry_symbol source_dir glue_dir extensions
  # shellcheck source=scripts/oracle/build.sh
  . "$harness/build.sh" || give_up "cannot load build rules"
  select_build || give_up "cannot read build settings"
  nc_install=$(python3 "$harness/netcdf-fortran.py" "$nc_action" "$DIR" 2>/dev/null) ||
    give_up "NetCDF Fortran: ${nc_install:-installer unavailable}"
  read -r nc_version nc_key <<< "$nc_install"
  [[ $nc_key =~ ^[0-9a-f]{64}$ ]] || give_up "invalid NetCDF Fortran installation"
  if [ "$nc_action" = prepare ]; then
    echo "${NC_REQUEST:-} ready"
    exit 0
  fi
  export NETCDF_ROOT="$DIR/netcdf-fortran/$nc_key/prefix"
  echo "oracle: $identity mode=$MODE pin=$PIN genmake_flags=\"$GENMAKE_FLAGS\""
  parts=("")
  if [ "$EXP" = cpl_aim+ocn ]; then
    [ "$RUNMODE" = coupled ] || give_up "cpl_aim+ocn requires coupled mode"
    parts=(_cpl _ocn _atm)
  elif [ "$RUNMODE" = coupled ]; then
    give_up "coupled mode requires cpl_aim+ocn"
  fi
  input_dirs=()
  run_path="verification/$EXP/run"
  for part in "${parts[@]}"; do
    if [ "$INPUT" != input ]; then
      input_dirs+=("input$part.$INPUT")
      run_path="verification/$EXP/tr_run.$INPUT"
    fi
    input_dirs+=("input$part")
  done
  if [ "$INPUT" != input ] || [ "$RUNMODE" = mth ] || [ "$RUNMODE" = coupled ]; then
    check_inputs "$PIN"
    if [ "$MODE" = compare ]; then check_inputs "$CAND"; fi
  fi
  ref_ranks=1 cand_ranks=1
  case "$RUNMODE" in
    single | mth) ;;
    mpi | coupled)
      if [ "$RUNMODE" = coupled ]; then
        ref_ranks=${#parts[@]} cand_ranks=${#parts[@]}
      else
        ref_ranks=$(mpi_ranks "$PIN") || give_up "missing or invalid code/SIZE.h_mpi at $PIN"
        if [ "$MODE" = compare ]; then
          cand_ranks=$(mpi_ranks "$CAND") || give_up "missing or invalid code/SIZE.h_mpi at $CAND"
        fi
      fi
      read -r mpi_version mpi_digest < "$harness/openmpi.pin" || give_up "missing Open MPI pin"
      mpi_install=$(python3 "$harness/openmpi.py" prepare "$DIR" "$NJOBS" 2>/dev/null) ||
        give_up "project Open MPI preparation failed: ${mpi_install:-installer unavailable}"
      read -r mpi_action mpi_key <<< "$mpi_install"
      [[ $mpi_key =~ ^[0-9a-f]{64}$ ]] || give_up "invalid Open MPI installation"
      # opal_wrapper prefers OMPI_MPI<field> over OMPI_<field>. Both override
      # the wrapper data, whose location can itself be redirected by OPAL.
      unset OMPI_{,MPI}{CC,CXX,FC,F77,CFLAGS,CXXFLAGS,FCFLAGS,FFLAGS,CPPFLAGS,LDFLAGS,LIBS}
      unset OPAL_{PREFIX,EXEC_PREFIX,DESTDIR,BINDIR,SBINDIR,LIBEXECDIR,DATAROOTDIR,DATADIR,SYSCONFDIR,SHAREDSTATEDIR}
      unset OPAL_{LOCALSTATEDIR,LIBDIR,INCLUDEDIR,INFODIR,MANDIR,PKGDATADIR,PKGLIBDIR,PKGINCLUDEDIR}
      export MPI_HOME="$DIR/openmpi/$mpi_key"
      export PATH="$MPI_HOME/bin:$PATH" LD_LIBRARY_PATH="$MPI_HOME/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      export MPI_INC_DIR="$MPI_HOME/include" CC="$MPI_HOME/bin/mpicc" FC="$MPI_HOME/bin/mpif77" F90C="$MPI_HOME/bin/mpif90"
      banner=$("$MPI_HOME/bin/mpirun" --version 2>/dev/null) &&
        [ "${banner%%$'\n'*}" = "mpirun (Open MPI) $mpi_version" ] || give_up "cannot read MPI version from project Open MPI"
      echo "oracle: project Open MPI $mpi_version $mpi_action, source $mpi_digest, installation $mpi_key"
      ;;
    *) give_up "unsupported input or run mode" ;;
  esac
  [ -n "$work" ] || new_work || give_up "could not create a directory for the checkouts"
  # ── Reference ──────────────────────────────────────────────────
  want=$(fingerprint) || give_up "could not read tools/build_options/$OPTFILE at the oracle pin $PIN"
  id=$(printf '%s\n' "$want" | sha1sum | cut -d ' ' -f 1)
  [ -n "$id" ] || give_up "could not compute the fingerprint id"
  entry="$DIR/cache/$PIN/$id/$ITEM"
  # Validate the candidate export too before starting either model. A directory
  # present in Git can still be missing from git archive (export-ignore).
  if [ "$MODE" = compare ]; then
    checkout cand "$CAND" || give_up "could not check out the candidate $CAND"
  fi
  if [ -d "$entry" ]; then
    if [ "$RUNMODE" = mth ]; then
      # A cache hit skips the reference checkout, but still needs valid inputs.
      thread_paths=()
      for dir in "${input_dirs[@]}"; do thread_paths+=("verification/$EXP/$dir/eedata.mth"); done
      export_tree "$work/thread-inputs.$INPUT" "$PIN" "${thread_paths[@]}" ||
        give_up "could not export eedata.mth at $PIN"
    fi
    echo "oracle: reference for $EXP at $PIN is cached for this compiler and CPU, fingerprint $id"
  else
    checkout ref "$PIN" || give_up "could not check out the oracle pin $PIN"
    build_and_run "$work/ref" "$ref_ranks" || give_up "the reference build or run failed${build_problem:+: $build_problem}"
    store "$work/ref/$run_path"
    echo "oracle: reference for $EXP at $PIN built and run, fingerprint $id"
  fi
  if [ "$MODE" = ref ]; then
    publish ready "$ITEM/$PIN"
    exit 0
  fi
  # ── Candidate: always build and run the fresh checkout ────────
  build_and_run "$work/cand" "$cand_ranks" || {
    verdict FAIL "the candidate build or run failed${build_problem:+: $build_problem}"
    exit 1
  }
  files=unknown # until the comparator reports how many files it compared
  summary=$(python3 "$harness/compare-runs.py" "$RUNMODE" "$entry" "$work/cand/$run_path" 2>&1)
  rc=$?
  printf '%s\n' "$summary"
  # The status alone proves nothing: python3 exits 0 on an empty file and 1 on a
  # crash. Both texts are printed by compare-runs.py; change them there and here.
  last=$(printf '%s' "$summary" | tail -1)
  identical='^compare: [0-9]+ monitor lines and ([0-9]+) files identical[.]$'
  differs='^compare: candidate does not reproduce the reference'
  if [ "$rc" -eq 0 ] && [[ $last =~ $identical ]]; then
    files=${BASH_REMATCH[1]}
    verdict PASS "$EXP: candidate $CAND reproduces pin $PIN — $last"
    exit 0
  elif [ "$rc" -eq 1 ] && printf '%s\n' "$summary" | grep -q "$differs"; then
    # A comparator that stopped after the headline may not have reported the count.
    count="$differs"' \([0-9]+ differences\): ([0-9]+) files compared$'
    while IFS= read -r line; do
      if [[ $line =~ $count ]]; then files=${BASH_REMATCH[1]}; break; fi
    done <<< "$summary"
    verdict FAIL "$EXP: candidate $CAND differs from pin $PIN"
    exit 1
  fi
  give_up "$EXP: the comparator could not compare the runs"
}

# Validate the entire task before touching any verdict. Read bytes to reject
# embedded NULs and a partial last line before the shell sees the rows.
task_manifest() {
  python3 - "$DIR" "$batch" "${SLURM_ARRAY_TASK_ID-}" "$PIN" "$CAND" <<'PY'
import pathlib, re, sys

def require(ok):
    if not ok:
        sys.exit("oracle: invalid sweep task")

root, batch, task, pin, candidate = sys.argv[1:]
root, batch = pathlib.Path(root).resolve(), pathlib.Path(batch)
require(batch.is_absolute() and not batch.is_symlink() and root in batch.resolve().parents)
require(re.fullmatch(r"0|[1-9][0-9]*", task))
require(all(re.fullmatch(r"[0-9a-f]{40}", rev) for rev in (pin, candidate)))
manifest = batch / (task + ".tsv")
require(manifest.is_file() and not manifest.is_symlink())
data = manifest.read_bytes()
require(data.isascii() and data.endswith(b"\n"))
seen, modes = set(), []
experiment = None
for row in data[:-1].split(b"\n"):
    fields = row.decode("ascii").split("\t")
    require(len(fields) == 3 and row not in seen)
    exp, name, mode = fields
    require(all(re.fullmatch(r"[\w.+-]+", s) and s not in (".", "..") for s in (exp, name)))
    require(mode in ("single", "mpi", "mth", "coupled") and exp == (experiment or exp))
    if not modes or modes[-1] != mode:
        require(mode not in modes)
        modes.append(mode)
    directory = root / "jobs" / exp / name / mode / candidate
    require(directory.resolve() == directory)
    experiment = exp
    seen.add(row)
sys.stdout.buffer.write(data)
PY
}

# Each item has its own log and process environment, including the MPI
# wrappers. Only this task's current pair of checkouts survives between items.
sweep_task() {
  local items previous="" worst=0 rc
  items=$(task_manifest) || exit 2
  MODE=compare
  # Clear the whole selection before launching anything. After a timeout,
  # missing verdicts must never look like the previous submission's PASS.
  while IFS=$'\t' read -r EXP INPUT RUNMODE; do
    select_item
    mkdir -p "$JOBDIR" && rm -f "$JOBDIR/$record" "$JOBDIR/slurm.log" || exit 2
  done <<< "$items"
  while IFS=$'\t' read -r EXP INPUT RUNMODE; do
    select_item
    if [ "$previous" != "$build_group" ]; then
      clear_work
      new_work || exit 2
      previous=$build_group
    fi
    echo "oracle: sweep $ITEM"
    # This child owns partial cache entries. The parent owns the checkouts.
    (trap 'work=""; cleanup' EXIT; run_item) < /dev/null > "$JOBDIR/slurm.log" 2>&1
    rc=$?
    if [ "$rc" -gt 2 ] || [ ! -s "$JOBDIR/$record" ]; then rc=2; fi
    if [ "$rc" -gt "$worst" ]; then worst=$rc; fi
  done <<< "$items"
  exit "$worst"
}

if [ "$#" -eq 8 ]; then
  sweep_task
else
  INPUT=$9 RUNMODE=${10}
  select_item
  [ "$nc_action" = prepare ] || rm -f "$JOBDIR/$record" || exit 2
  run_item
fi
