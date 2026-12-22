#!/bin/bash
# scripts/oracle/job.sh — runs inside a Slurm job on a compute node of the
# verification cluster. Submitted by scripts/oracle/hpc.sh; not run by hand.
#
# usage: job.sh DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS
#   DIR      oracle work directory on the cluster (holds repo.git, src/, jobs/)
#   EXP      experiment name under verification/
#   PIN      oracle pin: the commit whose pure-Fortran build is the reference
#   CAND     candidate commit
#   OPTFILE  file name under tools/build_options/
#   NJOBS    parallel make jobs
#   MODE     ref (build and run the reference) | compare (also the candidate)
#   GENMAKE_FLAGS  extra genmake2 options, from constraints.yaml
#                  refactor_contract.oracle.genmake_flags (may be empty)
#
# Reference and candidate get separate checkouts and are built and run in-tree,
# the way verification/testreport does, on the same node in the same job: the
# reference is only valid for the compiler and CPU it was produced on.
set -u

if [ "$#" -ne 8 ]; then
  echo "usage: job.sh DIR EXP PIN CAND OPTFILE NJOBS MODE GENMAKE_FLAGS" >&2
  exit 2
fi
DIR=$1 EXP=$2 PIN=$3 CAND=$4 OPTFILE=$5 NJOBS=$6 MODE=$7 GENMAKE_FLAGS=$8
JOBDIR="$DIR/jobs/$EXP/$CAND"
STATE="$DIR/state/$EXP"
mkdir -p "$STATE" "$DIR/src"
rm -f "$JOBDIR/verdict"

# verdict STATUS DETAIL — record the outcome where hpc.sh reads it.
verdict() {
  printf '%s\n%s\n' "$1" "$2" > "$JOBDIR/verdict"
  echo "oracle: $1 — $2"
}

# fingerprint SRC — what a cached reference is valid for.
fingerprint() {
  gfortran --version | head -1
  uname -m
  lscpu | sed -n 's/^Model name:[[:space:]]*//p' | head -1
  sha1sum < "$1/tools/build_options/$OPTFILE"
  echo "genmake2 flags: $GENMAKE_FLAGS"
}

# checkout ROLE SHA — a detached worktree of SHA at $DIR/src/ROLE-SHA.
checkout() {
  src="$DIR/src/$1-$2"
  if [ ! -e "$src/.git" ]; then
    git --git-dir="$DIR/repo.git" worktree prune
    git --git-dir="$DIR/repo.git" worktree add --quiet --detach --force "$src" "$2" || return 1
  fi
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
  git -C "$1" clean -fdxq -- "verification/$EXP/build" "verification/$EXP/run"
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

echo "oracle: experiment=$EXP mode=$MODE pin=$PIN candidate=$CAND genmake_flags=\"$GENMAKE_FLAGS\""

# Old candidate checkouts are evidence of past jobs, not state: drop them so the
# work directory stays bounded. The verdict files under jobs/ are kept.
for old in "$DIR"/src/cand-*; do
  [ -d "$old" ] && [ "$old" != "$DIR/src/cand-$CAND" ] &&
    git --git-dir="$DIR/repo.git" worktree remove --force "$old" 2>/dev/null
done

# ── Reference ──────────────────────────────────────────────────
checkout ref "$PIN" || { verdict ERROR "could not check out the oracle pin $PIN"; exit 2; }
ref_src="$DIR/src/ref-$PIN"
ref_run="$ref_src/verification/$EXP/run"
want=$(fingerprint "$ref_src")
if [ -f "$STATE/ref-$PIN.env" ] && [ "$(cat "$STATE/ref-$PIN.env")" = "$want" ] && [ -f "$ref_run/output.txt" ]; then
  echo "oracle: reference for $EXP at $PIN is cached for this compiler and CPU"
else
  rm -f "$STATE/ref-$PIN.env"
  build_and_run "$ref_src" || { verdict ERROR "the reference build or run failed"; exit 2; }
  printf '%s\n' "$want" > "$STATE/ref-$PIN.env"
  echo "oracle: reference for $EXP at $PIN built and run"
fi

if [ "$MODE" = ref ]; then
  verdict PASS "reference for $EXP at $PIN is ready"
  exit 0
fi
if [ "$MODE" != compare ]; then
  verdict ERROR "unknown mode \"$MODE\""
  exit 2
fi

# ── Candidate: always a fresh checkout, build and run ──────────
if [ -d "$DIR/src/cand-$CAND" ]; then
  git --git-dir="$DIR/repo.git" worktree remove --force "$DIR/src/cand-$CAND" || {
    verdict ERROR "could not remove the stale candidate checkout"
    exit 2
  }
fi
checkout cand "$CAND" || { verdict ERROR "could not check out the candidate $CAND"; exit 2; }
cand_src="$DIR/src/cand-$CAND"
build_and_run "$cand_src" || { verdict FAIL "the candidate build or run failed"; exit 1; }

summary=$(python3 "$JOBDIR/compare-runs.py" "$ref_run" "$cand_src/verification/$EXP/run" 2>&1)
rc=$?
printf '%s\n' "$summary"
case "$rc" in
  0) verdict PASS "$EXP: candidate $CAND reproduces pin $PIN — $(printf '%s' "$summary" | tail -1)"; exit 0 ;;
  1) verdict FAIL "$EXP: candidate $CAND differs from pin $PIN"; exit 1 ;;
  *) verdict ERROR "$EXP: the comparator could not compare the runs"; exit 2 ;;
esac
