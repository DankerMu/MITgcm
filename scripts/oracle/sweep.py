"""Enumerate comparison cases, hand a checked plan to Slurm and report results.

make sweep-list [REV=<commit>] prints the resolved commit and counts, followed
by exp, input, run mode (TSV). Keep each experiment's builds together.
"""
import collections
from contextlib import ExitStack
import fcntl
import hashlib
import json
from pathlib import Path
import os
import re
import stat
import subprocess
import sys
import tempfile
import time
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


def task_marker(folder, commit, exp):
    # Fixed-length name even for experiments near the filename length limit.
    return folder / ("pending." + report_digest(commit, exp))


def record_batch(batch, commit, array, experiments):
    """Record acceptance order, independent of completion order or job ID rollover."""
    (batch / "job-id").write_text(array + "\n")
    line = "\t".join([batch.name, array, *experiments]) + "\n"
    # One append per accepted array. Disjoint experiments may run concurrently.
    flags = os.O_WRONLY | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW | os.O_NONBLOCK
    fd = os.open(batch.parent / f"{commit}.tasks", flags, 0o600)
    with os.fdopen(fd, "ab") as log:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise ValueError("invalid task history")
        fcntl.flock(fd, fcntl.LOCK_EX)
        log.write(f"{report_digest(commit, line)}\t{line}".encode("ascii"))


def submit(commit, digest, *options):
    """On the login node, stage one immutable manifest per array index."""
    root = Path.cwd()
    batch = Path(__file__).resolve().parent
    if batch.parent != root / "sweeps":
        raise ValueError("invalid batch directory")
    manifests = checked_manifests(sys.stdin.buffer.read(), digest)
    experiments = [task.partition("\t")[0] for task in manifests]
    markers = [task_marker(batch.parent, commit, exp) for exp in experiments]
    records = []
    for index, manifest in enumerate(manifests):
        records.extend(case_directory(root, row.split("\t"), commit) for row in manifest.splitlines())
        (batch / f"{index}.tsv").write_text(manifest)
    return launch(batch, records, markers, options, (commit, experiments))


def submit_one(commit, exp, name, mode, *options):
    directory = case_directory(Path.cwd(), Case(exp, name, mode), commit)
    with tempfile.TemporaryDirectory(dir=directory) as saved:
        return launch(Path(saved), [directory], [directory / "compare-attempt"], options)


def launch(batch, records, markers, options, array=None):
    # Single attempts supersede array timeouts for this case until the next
    # array takes ownership. Rejection restores the previous owner.
    record_names = ("verdict", "slurm.log", "compare-attempt") if array else ("verdict", "slurm.log")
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

    def rollback_marker(path):
        if restore:
            path.unlink()

    with ExitStack() as cleanup:
        # A task may publish a verdict before we receive a usable ID. A
        # rejected retry must leave an earlier uncertain submission pending.
        for marker in markers:
            try:
                marker.touch(mode=0o600, exist_ok=False)
            except FileExistsError:
                info = marker.lstat()
                if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_size:
                    raise ValueError("invalid pending task")
            else:
                cleanup.callback(rollback_marker, marker)
        for index, directory in enumerate(records):
            for name in record_names:
                path, saved = directory / name, batch / f"{index}.{name}"
                if path.is_symlink() or path.is_dir():
                    raise ValueError("invalid sweep record")
                try:
                    path.rename(saved)
                except FileNotFoundError:
                    continue
                cleanup.callback(release, saved, path)
        # Stream the job ID immediately. Never forward the account banner.
        accepted = announced = False
        with subprocess.Popen(["sbatch", *options], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) as job:
            restore = False
            for line in job.stdout:
                announced |= b"Submitted" in line  # Even a damaged receipt can mean acceptance.
                match = re.match(rb"^Submitted batch job ([1-9][0-9]*)(?=\s|$)", line)
                if match and not accepted:
                    if array:
                        commit, experiments = array
                        record_batch(batch, commit, match[1].decode(), experiments)
                        for marker in markers:
                            marker.unlink()
                    print(match[0].decode(), flush=True)
                    accepted = True
            status = job.wait()
            # Newly published output also rules out a definite rejection.
            restore = (not announced and 0 < status < 128 and
                       not any(os.path.lexists(d / name) for d in records for name in record_names))
    return status if not array or (accepted and status in (0, 1)) else 2


def read_record(path):
    if not stat.S_ISREG(path.lstat().st_mode) or path.resolve() != path:
        raise ValueError("invalid sweep record")
    return path.read_bytes()


BATCH_SUFFIX = r"\.[a-zA-Z0-9]{10}"


def verdict_job(status, detail, metadata, commit, exp, receipts):
    if not metadata:
        return "unknown"  # Historical verdict or login-node preflight, never infer an array.
    line, = metadata
    digest, _, origin = line.partition(" ")
    if report_digest(f"{status}\n{detail}\n", origin + "\n") != digest:
        raise ValueError("damaged verdict origin")
    if re.fullmatch(r"compare [1-9][0-9]*", origin):
        return origin.split()[1]
    task = re.fullmatch("sweep (" + commit + BATCH_SUFFIX + r") (?:([1-9][0-9]*)_)?(0|[1-9][0-9]*)", origin)
    if not task or exp not in receipts:
        raise ValueError("invalid verdict origin")
    if receipts[exp] is None:
        return "unconfirmed"  # Keep the verdict but report the missing allocation as before.
    # The immutable manifest plus its accepted batch identify the task.
    # When Slurm also supplies its parent ID, both sources must agree.
    token, job = receipts[exp]
    array, index = job.split("_")
    if task[1] != token or task[3] != index or task[2] not in (None, array):
        raise ValueError("wrong sweep task")
    return job


def verdict(root, case, commit, pin, receipts, timed_out, *, packet=None, reread=False):
    """Validate the record against the requested case, never a readiness file."""
    exp, name, mode = case
    identity = f"experiment={exp} input={name} runmode={mode} candidate={commit} pin={pin}"
    try:
        if packet is None:
            path = case_directory(root, case, commit) / "verdict"
            packet = read_record(path)
        status, detail, *metadata, end = packet.decode().split("\n")
        job = verdict_job(status, detail, metadata, commit, exp, receipts)
        header, _, reason = detail.partition(" — ")
        fields = re.fullmatch(re.escape(identity) + r"(?: build=(pure|hybrid))? files=([0-9]+|unknown)", header)
        if not end and fields and reason.strip() and reason.isprintable():
            build, count = fields.groups()
            if status in ("FAIL", "ERROR"):
                return status, detail, job
            # A PASS requires the comparator's complete conclusion, including the same count.
            start = f"{exp}: candidate {commit} reproduces pin {pin} — compare: "
            # Only single-case history predating both build and origin can use #8's proof.
            qualifier = "(?:state )?" if reread and not build and not metadata else ""
            if (status == "PASS" and re.fullmatch(r"[1-9][0-9]*", count) and
                    re.fullmatch(re.escape(start) + rf"[1-9][0-9]* monitor lines and {count} {qualifier}files identical\.", reason)):
                return status, detail, job
    except FileNotFoundError:
        if timed_out and os.path.lexists(path.with_name("compare-attempt")):
            timed_out = False
        reason = "time limit" if timed_out else "missing verdict"
        return "ERROR", f"{identity} files=0 — {reason}", receipts[exp][1] if timed_out else "unknown"
    except (OSError, ValueError, RuntimeError):
        pass  # A broken file or a symlink loop invalidates just this case.
    if root is None:
        raise ValueError("invalid verdict")
    return "ERROR", f"{identity} files=0 — invalid verdict", "unknown"


def report_digest(request, report):
    return hashlib.sha256((request + report).encode()).hexdigest()


def task_history(folder, commit):
    latest = {}
    # Check for missing rows as well as short writes. Only the log defines
    # order, never the lexical order, modification time or value of an ID.
    missing = {p.parent.name for p in folder.glob(f"{commit}.*/job-id")}
    seen = set()
    try:
        data = read_record(folder / f"{commit}.tasks")
    except FileNotFoundError:
        if missing:
            raise ValueError("missing task history")
        return latest  # A candidate with only single-case comparisons has no array.
    for record in data.decode("ascii").splitlines(keepends=True):
        digest, _, line = record.partition("\t")
        if report_digest(commit, line) != digest:
            raise ValueError("incomplete task history")
        line = line.rstrip("\n")
        token, array, *experiments = line.split("\t")
        if (not re.fullmatch(commit + BATCH_SUFFIX, token) or not re.fullmatch(r"[1-9][0-9]*", array)
                or token in seen or not experiments or len(set(experiments)) != len(experiments)):
            raise ValueError("invalid array receipt")
        seen.add(token)
        for index, exp in enumerate(experiments):
            latest[component(exp)] = folder / token, array, index
        missing.discard(token)
    if missing or not latest:
        raise ValueError("incomplete task history")
    return latest


def allocation(fields):
    """Accept only final Slurm allocations. Never expose account or cancellation details."""
    if len(fields) != 3:
        return None
    state, elapsed, cpus = fields
    if re.fullmatch(r"CANCELLED(?: by [0-9]+|\+)?", state):
        state = "CANCELLED"
    terminal = ("COMPLETED", "TIMEOUT", "FAILED", "CANCELLED", "BOOT_FAIL", "DEADLINE",
                "NODE_FAIL", "OUT_OF_MEMORY", "PREEMPTED", "REVOKED")
    # A broken or truncated field must not inflate the total. Slurm counters
    # fit in unsigned 64-bit integers. A cancelled pending job used no CPUs.
    if state not in terminal or not all(re.fullmatch(r"[0-9]{1,20}", n) and int(n) < 2**64 for n in (elapsed, cpus)):
        return None
    if int(cpus) == 0 and (int(elapsed) or state not in ("CANCELLED", "DEADLINE", "REVOKED")):
        return None
    return state, int(elapsed), int(cpus)


def accounting(tasks, submitting):
    arrays = ",".join(sorted({key.partition("_")[0] for key in tasks}))
    command = ["sacct", "-n", "-X", "-P", "--array", "-j", arrays, "-o", "JobID,State,ElapsedRaw,AllocCPUS"]
    for attempt in range(2):
        # Bound a stalled accounting service. Discard its diagnostics and any partial output.
        result = subprocess.run(command, check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30)
        found = {}
        for row in result.stdout.decode("ascii", errors="replace").splitlines():
            key, *fields = row.split("|")
            if key in tasks:  # JobID is array_index, excluding .batch, .extern and other steps.
                found[key] = None if key in found else allocation(fields)
        if not submitting or attempt or all(found.get(key) for key in tasks):
            return found
        time.sleep(2)  # Accounting can briefly lag sbatch --wait.


def task_usage(root, commit, batch, manifests):
    expected = {m.partition("\t")[0]: m for m in manifests}
    pending = {exp for exp in expected if os.path.lexists(task_marker(root / "sweeps", commit, exp))}
    try:
        latest = task_history(root / "sweeps", commit)
    except (ValueError, OSError, RuntimeError):
        return dict.fromkeys(expected), dict.fromkeys(expected)
    usage = {}
    tasks = collections.defaultdict(list)
    for exp, manifest in expected.items():
        if exp in pending:
            usage[exp] = None
            continue
        if exp not in latest and not batch:
            continue
        usage[exp] = None  # Preserve other tasks' timing even if this manifest was lost.
        try:
            directory, array, index = latest[exp]
            if ((batch and directory != root / batch) or
                    read_record(directory / "job-id") != (array + "\n").encode() or
                    read_record(directory / f"{index}.tsv") != manifest.encode()):
                continue
            tasks[f"{array}_{index}"].append((exp, directory.name))
        except (KeyError, ValueError, OSError, RuntimeError):
            continue  # Missing, malformed or linked receipt. Do not guess another task.
    receipts = dict.fromkeys(usage)
    if tasks:
        try:
            found = accounting(tasks, batch)
        except (ValueError, OSError, subprocess.SubprocessError):
            found = {}  # The receipt still identifies the job even without timing data.
        for key, matches in tasks.items():
            if len(matches) == 1:  # A reused array ID cannot identify two experiments.
                exp, token = matches[0]
                receipts[exp] = token, key
                usage[exp] = found.get(key)
    return usage, receipts


def summary(directory, commit, pin, digest, request, batch, payload):
    """One read-only login-node invocation for both sweep and sweep-result."""
    root = Path(directory).resolve()
    manifests = checked_manifests((payload + "\n").encode(), digest)
    if batch and not re.fullmatch(rb"[1-9][0-9]*\n", read_record(root / batch / "job-id")):
        raise ValueError("no accepted submission")
    usage, receipts = task_usage(root, commit, batch, manifests)
    counts = collections.Counter()
    rows = []
    for manifest in manifests:
        for row in manifest.splitlines():
            case = Case(*row.split("\t"))
            task = usage.get(case.experiment)
            status, detail, job = verdict(root, case, commit, pin, receipts, task and task[0] == "TIMEOUT")
            counts[status] += 1
            rows.append(f"oracle: {status} — {detail} job={job}")
    if not rows:
        raise ValueError("empty sweep")
    cases = len(rows)
    total = 0
    for exp, task in usage.items():
        if task:
            state, seconds, cores = task
            rows.append(f"task: experiment={exp} state={state} elapsed_seconds={seconds} cpus={cores}")
            total += seconds * cores
        else:
            rows.append(f"task: experiment={exp} accounting unavailable")
    complete = all(usage.values())
    if usage:
        cost = f"core_seconds={total} core_hours={total / 3600:.6f}" if complete else "core_hours=unavailable"
        rows.append(f"accounting: tasks={len(usage)} {cost}")
    rows.append(f"sweep: candidate={commit} experiments={len(manifests)} cases={cases} "
                f"PASS={counts['PASS']} FAIL={counts['FAIL']} ERROR={counts['ERROR']}")
    status = 2 if counts["ERROR"] or not complete else int(bool(counts["FAIL"]))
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
        if sys.argv[1:2] == ["record"]:
            exp, name, mode, commit, action = sys.argv[2:]
            data = sys.stdin.buffer.read()
            # A single-case read can outlive its pin and has no array receipt.
            pin, = re.findall(rb" pin=([0-9a-f]{40}) ", data.partition(" — ".encode())[0])
            verdict(None, Case(exp, name, mode), commit, pin.decode(), {exp: None}, False,
                    packet=data, reread=action == "result")
            return 0
        if sys.argv[1:2] == ["receive"]:
            return receive(*sys.argv[2:])
        if sys.argv[1:2] == ["submit"]:
            return submit(*sys.argv[2:])
        if sys.argv[1:2] == ["compare"]:
            return submit_one(*sys.argv[2:])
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
