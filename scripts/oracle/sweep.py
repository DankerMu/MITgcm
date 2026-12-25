"""Enumerate comparison cases, hand a checked plan to Slurm and report results.

make sweep-list [REV=<commit>] prints the resolved commit and counts, followed
by exp, input, run mode (TSV). Keep each experiment's builds together.
"""
import collections
from contextlib import ExitStack
import hashlib
import json
from pathlib import Path
import os
import re
import stat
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


def selected_tasks(cases):
    """Keep the candidate's ordering, including adjacent modes for build reuse."""
    tasks = {}
    for case in cases:
        tasks.setdefault(case.experiment, []).append(case)
    full = len(tasks)
    if "EXPS" in os.environ:
        names = os.environ["EXPS"].split()
        if not names or len(names) != len(set(names)) or not set(names) <= tasks.keys():
            raise ValueError("invalid experiment selection")
        tasks = {k: v for k, v in tasks.items() if k in names}
    return full, list(tasks.values())


def plan(commit, cases, *limits):
    full, tasks = selected_tasks(cases)
    minutes = "-"  # Reading stored results requires no valid scheduling settings.
    if limits:
        cpus, parallel, hours = limits
        if not all(re.fullmatch(r"[1-9][0-9]*", n) for n in limits):
            raise ValueError("invalid sweep limits")
        minutes = int(hours) * 60 // (full * int(cpus))
        # Slurm treats time=0 as unlimited. Reject values outside signed 32-bit
        # option fields and the reserved high UINT16 values for cpus-per-task.
        if not 1 <= minutes < 2**31 or int(parallel) >= 2**31 or int(cpus) >= 65534:
            raise ValueError("invalid sweep resources")
    mpi = any(case.runmode in ("mpi", "coupled") for task in tasks for case in task)
    manifests = ["".join("\t".join(case) + "\n" for case in task) for task in tasks]
    data = json.dumps(manifests) + "\n"
    print(commit, len(tasks), minutes, "yes" if mpi else "no", hashlib.sha256(data.encode()).hexdigest())
    print(data, end="")


def checked_manifests(data, digest):
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("incomplete sweep transfer")
    return json.loads(data)


def case_directory(root, case, commit):
    exp, name, mode = case
    directory = root / "jobs" / component(exp) / component(name) / component(mode) / component(commit)
    if directory.resolve() != directory:
        raise ValueError("unexpected link in sweep output")
    return directory


def submit(commit, digest, *options):
    """On the login node, stage one immutable manifest per array index."""
    root = Path.cwd()
    batch = Path(__file__).resolve().parent
    if batch.parent != root / "sweeps":
        raise ValueError("invalid batch directory")
    manifests = checked_manifests(sys.stdin.buffer.read(), digest)
    records = []
    for index, manifest in enumerate(manifests):
        records.extend(case_directory(root, row.split("\t"), commit) for row in manifest.splitlines())
        (batch / f"{index}.tsv").write_text(manifest)
    # Withdraw stale evidence before sbatch can launch a task. Roll back
    # partial staging and definite rejection, never an uncertain submission.
    restore = True

    def release(saved, path):
        if restore:
            try:
                os.link(saved, path)
            except FileExistsError:
                return  # A newer publication wins.
            saved.unlink()

    with ExitStack() as cleanup:
        for index, directory in enumerate(records):
            for name in ("verdict", "slurm.log"):
                path, saved = directory / name, batch / f"{index}.{name}"
                if path.is_symlink() or path.is_dir():
                    raise ValueError("invalid sweep record")
                try:
                    path.rename(saved)
                except FileNotFoundError:
                    continue
                cleanup.callback(release, saved, path)
        # Record the array ID immediately. Never forward the account banner.
        accepted = announced = False
        with subprocess.Popen(["sbatch", *options], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) as job:
            restore = False
            for line in job.stdout:
                announced |= b"Submitted" in line  # Even a damaged receipt can mean acceptance.
                match = re.match(rb"^Submitted batch job ([1-9][0-9]*)(?=\s|$)", line)
                if match and not accepted:
                    (batch / "job-id").write_bytes(match[1] + b"\n")
                    print(match[0].decode(), flush=True)
                    accepted = True
            status = job.wait()
            restore = not announced and 0 < status < 128
    return status if accepted and status in (0, 1) else 2


def read_record(path):
    if not stat.S_ISREG(path.lstat().st_mode) or path.resolve() != path:
        raise ValueError("invalid sweep record")
    return path.read_bytes()


def verdict(root, case, commit, pin):
    """Validate both record lines against the requested case, never a readiness file."""
    exp, name, mode = case
    identity = f"experiment={exp} input={name} runmode={mode} candidate={commit} pin={pin}"
    try:
        path = case_directory(root, case, commit) / "verdict"
        status, detail, end = read_record(path).decode().split("\n")
        header, _, reason = detail.partition(" — ")
        prefix = identity + " files="
        count = header[len(prefix):]
        if (not end and header.startswith(prefix) and re.fullmatch(r"[0-9]+|unknown", count)
                and reason.strip() and reason.isprintable()):
            if status in ("FAIL", "ERROR"):
                return status, detail
            # A PASS requires the comparator's complete conclusion, including the same count.
            start = f"{exp}: candidate {commit} reproduces pin {pin} — compare: "
            if (status == "PASS" and re.fullmatch(r"[1-9][0-9]*", count) and
                    re.fullmatch(re.escape(start) + rf"[1-9][0-9]* monitor lines and {count} files identical\.", reason)):
                return status, detail
    except FileNotFoundError:
        return "ERROR", f"{identity} files=0 — missing verdict"
    except (OSError, ValueError, RuntimeError):
        pass  # A broken file or a symlink loop invalidates just this case.
    return "ERROR", f"{identity} files=0 — invalid verdict"


def report_digest(request, report):
    return hashlib.sha256((request + report).encode()).hexdigest()


def summary(directory, commit, pin, digest, request, batch, payload):
    """One read-only login-node invocation for both sweep and sweep-result."""
    root = Path(directory).resolve()
    manifests = checked_manifests((payload + "\n").encode(), digest)
    if batch and not re.fullmatch(rb"[1-9][0-9]*\n", read_record(root / batch / "job-id")):
        raise ValueError("no accepted submission")
    counts = collections.Counter()
    rows = []
    for manifest in manifests:
        for row in manifest.splitlines():
            status, detail = verdict(root, Case(*row.split("\t")), commit, pin)
            counts[status] += 1
            rows.append(f"oracle: {status} — {detail}")
    if not rows:
        raise ValueError("empty sweep")
    rows.append(f"sweep: candidate={commit} experiments={len(manifests)} cases={len(rows)} "
                f"PASS={counts['PASS']} FAIL={counts['FAIL']} ERROR={counts['ERROR']}")
    status = 2 if counts["ERROR"] else int(bool(counts["FAIL"]))
    # Bind the complete reply, including the exit status, to this invocation.
    report = json.dumps([status, rows])
    print(report_digest(request, report), report)


def receive(request):
    digest, _, report = sys.stdin.readline().rstrip("\n").partition(" ")
    if report_digest(request, report) != digest:
        raise ValueError("invalid sweep reply")
    status, rows = json.loads(report)
    print("\n".join(rows))
    return status


def main():
    try:
        if sys.argv[1:2] == ["receive"]:
            return receive(*sys.argv[2:])
        if sys.argv[1:2] == ["submit"]:
            return submit(*sys.argv[2:])
        if sys.argv[1:2] == ["summary"]:
            summary(*sys.argv[2:])
            return 0
        commit, cases = sweep_scope(os.environ.get("REV"))
        if sys.argv[1:2] == ["plan"]:
            plan(commit, cases, *sys.argv[2:])
            return 0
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
