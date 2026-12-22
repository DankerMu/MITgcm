#!/usr/bin/env bash
# scripts/oracle/hpc.sh — drive the oracle on the verification cluster.
#
#   hpc.sh ref     [EXP]        build and run the pinned pure-Fortran reference
#   hpc.sh compare [EXP] [REV]  build and run commit REV (default HEAD) and
#                               compare it against the reference
#   hpc.sh result  [EXP] [REV]  print the stored verdict of an earlier job
#
# The model is never built or run on the local machine. Code under test travels
# as commits (git push over SSH into a bare repository on the cluster), so a
# verdict is bound to an exact commit; the harness (job.sh, compare-runs.py) is
# sent from this working tree. Connection settings live in the untracked
# .hpc.env (see .hpc.env.example). bash 3.2 compatible.
#
# exit 0  PASS    exit 1  FAIL    exit 2  the job could not be run or read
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
  ref | compare | result) ;;
  *) die "usage: hpc.sh ref [EXP] | compare [EXP] [REV] | result [EXP] [REV]" ;;
esac

if [ -f "$ROOT/.hpc.env" ]; then
  # shellcheck disable=SC1091
  . "$ROOT/.hpc.env"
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
flags=$(constraint refactor_contract.oracle.genmake_flags) || exit 2
printf '%s\n' "$flags" | grep -Eq '^[A-Za-z0-9_=. -]*$' ||
  die "refactor_contract.oracle.genmake_flags holds characters outside [A-Za-z0-9_=. -]: \"$flags\""
exp="${2:-}"
if [ -z "$exp" ]; then
  exp=$(constraint refactor_contract.oracle.smoke_experiment) || exit 2
fi
printf '%s' "$exp" | grep -Eq '^[A-Za-z0-9_.+-]+$' || die "invalid experiment name \"$exp\""

if [ "$mode" = ref ]; then
  sha="$pin"
else
  sha=$(git -C "$ROOT" rev-parse --verify --quiet "${3:-HEAD}^{commit}") ||
    die "\"${3:-HEAD}\" is not a commit"
fi
git -C "$ROOT" cat-file -e "$pin^{commit}" 2>/dev/null ||
  die "oracle pin \"$pin\" is not in this clone — fetch full history"
git -C "$ROOT" cat-file -e "$sha:verification/$exp/code" 2>/dev/null ||
  die "experiment \"$exp\" has no verification/$exp/code at $sha"

ssh_do() {
  ssh -o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=30 "$host" "$@"
}

# $USER and friends in MITGCM_HPC_DIR are expanded by the cluster's shell.
remote_dir=$(ssh_do "echo $dir_template") || die "cannot reach \"$host\" over SSH"
case "$remote_dir" in
  /*) ;;
  *) die "MITGCM_HPC_DIR must resolve to an absolute path on the cluster, got \"$remote_dir\"" ;;
esac
jobdir="$remote_dir/jobs/$exp/$sha"

finish() {
  status=$(ssh_do "sed -n 1p '$jobdir/verdict' 2>/dev/null")
  detail=$(ssh_do "sed -n 2p '$jobdir/verdict' 2>/dev/null")
  case "$status" in
    PASS) echo "oracle: PASS — $detail"; exit 0 ;;
    FAIL) echo "oracle: FAIL — $detail" >&2; exit 1 ;;
    ERROR) echo "oracle: ERROR — $detail" >&2; exit 2 ;;
    *) die "no verdict recorded for $exp at $sha (job still queued or running? re-check with 'make compare-result')" ;;
  esac
}

if [ "$mode" = result ]; then
  ssh_do "tail -n 25 '$jobdir/slurm.log' 2>/dev/null"
  finish
fi

if [ "$mode" = compare ] && [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
  echo "oracle: note — uncommitted changes are not part of the verified commit ${sha:0:9}"
fi

# ── Send the commits ───────────────────────────────────────────
fresh=$(ssh_do "mkdir -p '$remote_dir/jobs' && if [ -d '$remote_dir/repo.git' ]; then echo no; else git init --quiet --bare '$remote_dir/repo.git' && echo yes; fi") ||
  die "cannot create \"$remote_dir\" on the cluster"
if [ "$fresh" = yes ]; then
  # Seeding from the public origin is far faster than pushing the whole history
  # from this machine. Best effort: the push below sends whatever is missing.
  origin=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)
  case "$origin" in
    https://*)
      echo "oracle: seeding the cluster repository from origin (first use only)"
      ssh_do "git --git-dir='$remote_dir/repo.git' fetch --quiet '$origin' '+refs/heads/*:refs/seed/*'" ||
        echo "oracle: seeding failed; pushing the full history instead"
      ;;
  esac
fi
# One refspec per distinct commit: git rejects two sources for one destination.
refspecs="$pin:refs/oracle/$pin"
if [ "$sha" != "$pin" ]; then
  refspecs="$refspecs $sha:refs/oracle/$sha"
fi
# shellcheck disable=SC2086  # intended: one argument per refspec
git -C "$ROOT" push --quiet "$host:$remote_dir/repo.git" $refspecs ||
  die "git push to the cluster repository failed"

# ── Send the harness and submit ────────────────────────────────
ssh_do "mkdir -p '$jobdir'" || die "cannot create the job directory on the cluster"
ssh_do "cat > '$jobdir/job.sh'" < "$ROOT/scripts/oracle/job.sh" || die "cannot upload job.sh"
ssh_do "cat > '$jobdir/compare-runs.py'" < "$ROOT/scripts/oracle/compare-runs.py" ||
  die "cannot upload compare-runs.py"

echo "oracle: submitting $mode for $exp at ${sha:0:9} (pin ${pin:0:9}) and waiting for the job"
# Submitted from the work directory: the site only accepts jobs whose working
# directory is on the scratch file system. sbatch --wait returns the job's exit.
ssh_do "cd '$remote_dir' && rm -f '$jobdir/verdict' '$jobdir/slurm.log' && sbatch --wait --job-name=mitgcm-oracle ${partition:+--partition=$partition} --ntasks=1 --cpus-per-task=$cpus --time=$minutes --output='$jobdir/slurm.log' '$jobdir/job.sh' '$remote_dir' '$exp' '$pin' '$sha' '$optfile' '$cpus' '$mode' '$flags'"
rc=$?
if [ "$rc" -eq 255 ]; then
  die "the SSH connection dropped while waiting; the job keeps running — re-check with 'make compare-result'"
fi
ssh_do "cat '$jobdir/slurm.log' 2>/dev/null"
finish
