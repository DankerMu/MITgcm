#!/usr/bin/env python3
"""compare-runs.py — compare: a candidate run directory reproduces the reference.

usage: compare-runs.py {single|mpi} <reference-run-dir> <candidate-run-dir>

Compare regular files by relative path and byte content. In standard output
and error, compare every line except for timing and build identity values.
The reference must contain both monitor statistics and model state.

exit 0  identical      exit 1  the runs differ      exit 2  unable to compare
"""
from itertools import zip_longest
import os
import re
import stat
import sys

STDOUT_NAME = "output.txt"
MONITOR_FILE = {"single": STDOUT_NAME, "mpi": "STDOUT.0000"}
MONITOR_TAG = b"%MON"
STATE_SUFFIXES = (".data", ".meta", ".nc")
# Checkout metadata and the harness's own preparation log are not model output.
EXCLUDED = (".gitignore", "prepare_run.log")
MAX_REPORTED = 20

# print.F, timers.F and eeintro_msg.F supply the prefix, labels and padding.
# Capture everything that must stay fixed, including the final line break.
VARIABLE_LINE = re.compile(
    rb"(\(PID\.TID [0-9]{4}\.[0-9]{4}\) )"
    rb"(?:( {10}User time:| {8}System time:| {4}Wall clock time:) +"
    rb"[+-]?[0-9]+(?:\.[0-9]*)?(?:E[+-][0-9]+)?"
    rb"|(// Build (?:user|host): {8})[A-Za-z0-9_.-]+"
    rb"|(// Build date: {8})(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun) "
    rb"(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) (?: [1-9]|[12][0-9]|3[01]) "
    rb"(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9] (?:[AP]M )?[A-Z]+ [0-9]{4})"
    rb"(\n?)"
)


def classify(run_dir):
    """Collect regular output paths without following links or losing scan errors."""
    if not stat.S_ISDIR(os.lstat(run_dir).st_mode):
        raise ValueError(f"not a run directory: {run_dir}")
    files = set()
    pending = [""]
    while pending:
        parent = pending.pop()
        with os.scandir(os.path.join(run_dir, parent)) as entries:
            for entry in sorted(entries, key=lambda e: e.name):
                name = os.path.join(parent, entry.name)
                mode = entry.stat(follow_symlinks=False).st_mode
                if stat.S_ISLNK(mode):
                    continue
                if stat.S_ISDIR(mode):
                    pending.append(name)
                elif not stat.S_ISREG(mode):
                    raise ValueError(f"not a regular file: {name}")
                elif entry.name not in EXCLUDED:
                    files.add(name)
    return files


def is_stream(name):
    base = os.path.basename(name)
    return base in (STDOUT_NAME, "stderr.txt") or base.startswith(("STDOUT.", "STDERR."))


def same_line(left, right):
    if left == right:
        return True
    if left is None or right is None:
        return False
    a = VARIABLE_LINE.fullmatch(left)
    b = VARIABLE_LINE.fullmatch(right)
    return a is not None and b is not None and a.groups() == b.groups()


def line_text(line):
    return "<EOF>" if line is None else repr(line)


def stream_differences(name, left, right):
    # Binary lines preserve invalid bytes, line endings and a missing last newline.
    with open(left, "rb") as a, open(right, "rb") as b:
        for number, (expected, actual) in enumerate(zip_longest(a, b), 1):
            if not same_line(expected, actual):
                yield (f"{name}  line {number} differs: expected {line_text(expected)}, "
                       f"got {line_text(actual)}")


def same_bytes(left, right):
    if os.path.getsize(left) != os.path.getsize(right):
        return False
    with open(left, "rb") as a, open(right, "rb") as b:
        while True:
            chunk_a, chunk_b = a.read(1 << 20), b.read(1 << 20)
            if chunk_a != chunk_b:
                return False
            if not chunk_a:
                return True


def fail_usage(message):
    print(f"compare: {message}", file=sys.stderr)
    return 2


def differences(ref_dir, cand_dir, reference, candidate, paired):
    for name in sorted(reference - candidate):
        yield f"{name}  file missing from the candidate run"
    for name in sorted(candidate - reference):
        yield f"{name}  file missing from the reference run"
    for name in sorted(paired):
        left, right = os.path.join(ref_dir, name), os.path.join(cand_dir, name)
        if is_stream(name):
            yield from stream_differences(name, left, right)
        elif not same_bytes(left, right):
            yield f"{name}  file differs byte-for-byte"


def compare_runs(ref_dir, cand_dir, monitor):
    reference = classify(ref_dir)
    candidate = classify(cand_dir)
    if monitor not in reference:
        return fail_usage(f'reference run has no {monitor}: "{ref_dir}"')
    with open(os.path.join(ref_dir, monitor), "rb") as output:
        ref_mon = sum(MONITOR_TAG in line for line in output)
    if not ref_mon:
        return fail_usage(f'reference {monitor} has no "{MONITOR_TAG.decode()}" lines — nothing would be compared')
    if not any(name.endswith(STATE_SUFFIXES) for name in reference):
        return fail_usage("reference run has no .data/.meta/.nc state files — nothing would be compared")

    violations = []
    paired = reference & candidate
    count = 0
    for violation in differences(ref_dir, cand_dir, reference, candidate, paired):
        count += 1
        if count <= MAX_REPORTED:
            violations.append(violation)

    # job.sh checks these two messages together with the exit status.
    if count:
        print(f"compare: candidate does not reproduce the reference ({count} differences): "
              f"{len(paired)} files compared", file=sys.stderr)
        for line in violations:
            print(f"  {line}", file=sys.stderr)
        if count > MAX_REPORTED:
            print(f"  ... and {count - MAX_REPORTED} more", file=sys.stderr)
        print("  fix: correct the candidate. Never edit the reference, the pin or this comparator to get green.",
              file=sys.stderr)
        return 1

    print(f"compare: {ref_mon} monitor lines and {len(paired)} files identical.")
    return 0


def main(argv):
    if len(argv) != 4:
        return fail_usage("usage: compare-runs.py {single|mpi} <reference-run-dir> <candidate-run-dir>")
    if argv[1] not in MONITOR_FILE:
        return fail_usage(f"unsupported run mode: {argv[1]}")
    try:
        return compare_runs(argv[2], argv[3], MONITOR_FILE[argv[1]])
    except (OSError, ValueError) as error:
        return fail_usage(str(error))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
