#!/bin/bash
# scripts/oracle/job.sh — runs inside a Slurm job on a compute node of the
# verification cluster. Submitted by scripts/oracle/hpc.sh; not run by hand.
#
# usage: job.sh DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS INPUT RUNMODE
#   DIR      oracle work directory on the cluster (layout below)
#   EXP      experiment name under verification/
#   PIN      oracle pin: the commit whose pure-Fortran build is the reference
#   CAND     candidate commit (ignored for ref)
#   OPTFILE  file name under tools/build_options/
#   NJOBS    parallel make jobs
#   MODE     ref (build and run the reference) | compare (also the candidate)
#   GENMAKE_FLAGS  extra genmake2 options, from constraints.yaml
#                  refactor_contract.oracle.genmake_flags (may be empty)
#   INPUT RUNMODE  input set and run mode from hpc.sh
#
# Reference and candidate get separate checkouts and are built and run in-tree,
# the way verification/testreport does, on the same kind of node: the
# reference is only valid for the compiler and CPU it was produced on.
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

if [ "$#" -ne 10 ]; then
  echo "usage: job.sh DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS INPUT RUNMODE" >&2
  exit 2
fi
DIR=$1 EXP=$2 PIN=$3 CAND=$4 OPTFILE=$5 NJOBS=$6 MODE=$7 GENMAKE_FLAGS=$8
INPUT=$9 RUNMODE=${10}
ITEM="$EXP/$INPUT/$RUNMODE"
identity="experiment=$EXP input=$INPUT runmode=$RUNMODE"
case "$MODE" in
  ref) JOBDIR="$DIR/references/$ITEM/$PIN" record=preparation ;;
  compare) JOBDIR="$DIR/jobs/$ITEM/$CAND" record=verdict; identity="$identity candidate=$CAND" ;;
  *) echo "oracle: unknown mode \"$MODE\"" >&2; exit 2 ;;
esac
mkdir -p "$DIR/src"
rm -f "$JOBDIR/$record" || exit 2

# Publish the two lines together so a concurrent reader cannot see half a record.
publish() {
  printf '%s\n%s\n' "$1" "$2" > "$JOBDIR/$record.$$" && mv -f "$JOBDIR/$record.$$" "$JOBDIR/$record" || exit 2
}
files=0 # no comparison attempted yet
verdict() {
  local detail="$identity pin=$PIN files=$files — $2"
  publish "$1" "$detail"
  echo "oracle: $1 — $detail"
}

# give_up DETAIL — end without a judgment of the candidate.
give_up() {
  if [ "$MODE" = ref ]; then
    publish unavailable "$1"
  else
    verdict ERROR "$1"
  fi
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

# fingerprint — what a cached reference is valid for.
fingerprint() {
  gfortran --version | head -1
  uname -m
  lscpu | sed -n 's/^Model name:[[:space:]]*//p' | head -1
  git --git-dir="$DIR/repo.git" show "$PIN:tools/build_options/$OPTFILE" | sha1sum
  statuses=("${PIPESTATUS[@]}") # unread, every optfile would have the same checksum
  [ "${statuses[0]}" -eq 0 ] || return 1
  echo "genmake2 flags: $GENMAKE_FLAGS"
}

# checkout ROLE SHA — export the tree of SHA to $work/ROLE.
checkout() {
  src="$work/$1"
  mkdir "$src" || return 1
  # -m: with commit times, a node whose clock is behind would see future sources.
  git --git-dir="$DIR/repo.git" archive "$2" | tar -xmf - -C "$src"
  statuses=("${PIPESTATUS[@]}") # both: BSD tar accepts the empty input of a failed git
  [ "${statuses[*]}" = "0 0" ] || return 1
  if [ ! -d "$src/verification/$EXP/code" ] || [ ! -d "$src/verification/$EXP/input" ]; then
    echo "oracle: experiment \"$EXP\" has no code/ and input/ directory at $2" >&2
    return 1
  fi
}

# build_and_run SRC — genmake2, make, link inputs, run, in-tree like testreport's
# single-process forward test: default code/ and input/, no MPI, no threads.
# Compiler options come from the optfile plus GENMAKE_FLAGS.
# shellcheck disable=SC2086  # intended: GENMAKE_FLAGS is a list of options
build_and_run() {
  exp_dir="$1/verification/$EXP"
  (
    cd "$exp_dir/build" &&
      ../../../tools/genmake2 -mods=../code "-of=../../../tools/build_options/$OPTFILE" $GENMAKE_FLAGS > genmake.log 2>&1 &&
      make depend > depend.log 2>&1 &&
      make "-j$NJOBS" > make.log 2>&1
  ) || {
    echo "oracle: build failed in $exp_dir/build; last lines of the logs:" >&2
    tail -n 15 "$exp_dir/build/genmake.log" "$exp_dir/build/make.log" 2>/dev/null | sed 's/^/  /' >&2
    return 1
  }
  (
    cd "$exp_dir/run" || exit 1
    for f in ../input/*; do
      name=$(basename "$f")
      if [ ! -d "$f" ] && [ ! -r "$name" ]; then
        ln -sf "$f" "$name"
      fi
    done
    if [ -x ./prepare_run ]; then
      ./prepare_run > prepare_run.log 2>&1
    fi
    ulimit -s unlimited 2>/dev/null
    ../build/mitgcmuv > output.txt 2> stderr.txt
  )
  if ! grep -q 'PROGRAM MAIN: Execution ended Normally' "$exp_dir/run/output.txt" 2>/dev/null; then
    echo "oracle: run did not end normally in $exp_dir/run; last lines of output.txt and stderr.txt:" >&2
    tail -n 10 "$exp_dir/run/output.txt" "$exp_dir/run/stderr.txt" 2>/dev/null | sed 's/^/  /' >&2
    return 1
  fi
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

echo "oracle: $identity mode=$MODE pin=$PIN genmake_flags=\"$GENMAKE_FLAGS\""
[ "$INPUT" = input ] && [ "$RUNMODE" = single ] || give_up "unsupported input or run mode"

work=$(mktemp -d "$DIR/src/job.XXXXXX") || give_up "could not create a directory for the checkouts"

# ── Reference ──────────────────────────────────────────────────
want=$(fingerprint) || give_up "could not read tools/build_options/$OPTFILE at the oracle pin $PIN"
id=$(printf '%s\n' "$want" | sha1sum | cut -d ' ' -f 1)
[ -n "$id" ] || give_up "could not compute the fingerprint id"
entry="$DIR/cache/$PIN/$id/$ITEM"
if [ -d "$entry" ]; then
  echo "oracle: reference for $EXP at $PIN is cached for this compiler and CPU, fingerprint $id"
else
  checkout ref "$PIN" || give_up "could not check out the oracle pin $PIN"
  build_and_run "$work/ref" || give_up "the reference build or run failed"
  store "$work/ref/verification/$EXP/run"
  echo "oracle: reference for $EXP at $PIN built and run, fingerprint $id"
fi

if [ "$MODE" = ref ]; then
  publish ready "$ITEM/$PIN"
  exit 0
fi

# ── Candidate: always a fresh checkout, build and run ──────────
checkout cand "$CAND" || give_up "could not check out the candidate $CAND"
build_and_run "$work/cand" || { verdict FAIL "the candidate build or run failed"; exit 1; }

files=unknown # until the comparator reports how many files it compared
summary=$(python3 "$JOBDIR/compare-runs.py" "$RUNMODE" "$entry" "$work/cand/verification/$EXP/run" 2>&1)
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
