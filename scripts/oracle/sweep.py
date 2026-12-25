"""List the comparison cases in a candidate commit without contacting the cluster.

make sweep-list [REV=<commit>] prints the resolved commit and counts, followed
by exp, input, run mode (TSV). Keep each experiment's builds together.
"""
import collections
import os
import re
import subprocess
import sys
from typing import NamedTuple


class Case(NamedTuple):
    experiment: str
    input: str
    runmode: str


def read_git(*args):
    # Only local objects: a partial clone must not invoke SSH to fetch a tree.
    env = dict(os.environ, GIT_NO_LAZY_FETCH="1", GIT_ALLOW_PROTOCOL="")
    return subprocess.run(["git", "--no-replace-objects", *args], env=env, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout


def sweep_tree(commit):
    """Collect real directories and files, not links or lookalike prefixes."""
    try:
        raw = read_git("ls-tree", "-rzt", "--full-tree", commit + ":verification")
    except subprocess.CalledProcessError as error:
        raise ValueError("cannot read candidate tree at verification/") from error
    if not raw.endswith(b"\0"):
        raise ValueError("missing or incomplete verification tree")
    experiments = {}
    for record in raw[:-1].split(b"\0"):
        metadata, path = record.split(b"\t", 1)
        mode, kind, _ = metadata.split()
        exp, slash, rel = os.fsdecode(path).partition("/")
        if not slash:
            if kind == b"tree":
                experiments[exp] = (set(), set())
            continue
        dirs, files = experiments[exp]
        if kind == b"tree" and "/" not in rel:
            dirs.add(rel)
        elif mode in (b"100644", b"100755"):
            files.add(rel)
    return experiments


def component(name):
    # Use the same single path components accepted by hpc.sh.
    if name in (".", "..") or not re.fullmatch(r"[a-zA-Z0-9_.+-]+", name):
        raise ValueError(f"invalid case name: {name!a}")
    return name


def input_sets(dirs, primary):
    prefix = primary + "."
    inputs = ["input"]
    for path in sorted(dirs):
        if path.startswith(prefix):
            suffix = component(path[len(prefix):])
            if suffix == "input":
                raise ValueError(f"{path} conflicts with the main input")
            inputs.append(suffix)
    return inputs


def cases_for(exp, dirs, files):
    if exp == "cpl_aim+ocn":
        # Each coupled case runs all three components with the same input set.
        roots = ("input_cpl", "input_ocn", "input_atm")
        for root in roots:
            if root not in dirs:
                raise ValueError(f"{exp} is missing {root}/")
        inputs = input_sets(dirs, roots[0])
        if any(input_sets(dirs, root) != inputs for root in roots[1:]):
            raise ValueError(f"{exp} has inconsistent component input sets")
        for name in inputs:
            yield Case(exp, name, "coupled")
    elif "code" in dirs and "input" in dirs:
        component(exp)
        inputs = input_sets(dirs, "input")
        for name in inputs:
            yield Case(exp, name, "single")
        if "code/SIZE.h_mpi" in files:
            for name in inputs:
                yield Case(exp, name, "mpi")
        if "input/eedata.mth" in files:
            for name in inputs:
                directory = "input" if name == "input" else f"input.{name}"
                if f"{directory}/eedata.mth" in files:
                    yield Case(exp, name, "mth")


def sweep_scope(revision):
    """Resolve once, then validate the whole scope before publishing any case."""
    try:
        # Peel the resolved object, not a path that could itself end in ^{commit}.
        resolve = ("rev-parse", "--verify", "--quiet", "--end-of-options")
        obj = read_git(*resolve, revision or "HEAD").decode("ascii").strip()
        commit = read_git(*resolve, obj + "^{commit}").decode("ascii").strip()
    except subprocess.CalledProcessError as error:
        raise ValueError("REV does not name a commit") from error
    experiments = sweep_tree(commit)
    cases = [case for exp in sorted(experiments) for case in cases_for(exp, *experiments[exp])]
    if not cases:
        raise ValueError("no experiments in scope")
    return commit, cases


def main():
    try:
        commit, cases = sweep_scope(os.environ.get("REV"))
    except (OSError, ValueError) as error:
        print(f"sweep: {error}", file=sys.stderr)
        return 2
    counts = collections.Counter(case.runmode for case in cases)
    modes = " ".join(f"{mode}={counts[mode]}" for mode in ("single", "mpi", "mth", "coupled"))
    experiments = len({case.experiment for case in cases})
    print(f"sweep: candidate={commit} experiments={experiments} cases={len(cases)} {modes}")
    for case in cases:
        print(*case, sep="\t")
    return 0


if __name__ == "__main__":
    sys.exit(main())
