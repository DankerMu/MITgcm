#!/usr/bin/env python3
"""compare-runs.py — compare: a candidate run directory reproduces the reference.

usage: compare-runs.py single <reference-run-dir> <candidate-run-dir>

Compare regular files by relative path and byte content, except that the
top-level output.txt contributes only its %MON lines. Skip input symlinks.
The reference must contain both monitor statistics and model state.

exit 0  identical      exit 1  the runs differ      exit 2  unable to compare
"""
import os
import stat
import sys

STDOUT_NAME = "output.txt"
MONITOR_TAG = "%MON"
STATE_SUFFIXES = (".data", ".meta", ".nc")
# Checkout metadata and the harness's own preparation log are not model output.
EXCLUDED = (".gitignore", "prepare_run.log")
MAX_REPORTED = 20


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


def monitor_lines(run_dir):
    path = os.path.join(run_dir, STDOUT_NAME)
    with open(path, encoding="utf-8", errors="surrogateescape") as handle:
        return [line.rstrip("\n") for line in handle if MONITOR_TAG in line]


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


def compare_runs(ref_dir, cand_dir):
    reference = classify(ref_dir)
    candidate = classify(cand_dir)
    if STDOUT_NAME not in reference:
        return fail_usage(f'reference run has no {STDOUT_NAME}: "{ref_dir}"')
    ref_mon = monitor_lines(ref_dir)
    if not ref_mon:
        return fail_usage(f'reference {STDOUT_NAME} has no "{MONITOR_TAG}" lines — nothing would be compared')
    if not any(name.endswith(STATE_SUFFIXES) for name in reference):
        return fail_usage("reference run has no .data/.meta/.nc state files — nothing would be compared")

    violations = []
    paired = reference & candidate
    if STDOUT_NAME in paired:
        cand_mon = monitor_lines(cand_dir)
        if len(ref_mon) != len(cand_mon):
            violations.append(f'{STDOUT_NAME}  monitor line count: expected "{len(ref_mon)}", got "{len(cand_mon)}"')
        for index, (expected, actual) in enumerate(zip(ref_mon, cand_mon), 1):
            if expected != actual:
                violations.append(f'{STDOUT_NAME}  monitor line {index} differs: expected "{expected}", got "{actual}"')
    for name in sorted(reference - candidate):
        violations.append(f"{name}  file missing from the candidate run")
    for name in sorted(candidate - reference):
        violations.append(f"{name}  file missing from the reference run")
    for name in sorted(paired - {STDOUT_NAME}):
        if not same_bytes(os.path.join(ref_dir, name), os.path.join(cand_dir, name)):
            violations.append(f"{name}  file differs byte-for-byte")

    # job.sh checks these two messages together with the exit status.
    if violations:
        print(f"compare: candidate does not reproduce the reference ({len(violations)} differences): "
              f"{len(paired)} files compared", file=sys.stderr)
        for line in violations[:MAX_REPORTED]:
            print(f"  {line}", file=sys.stderr)
        if len(violations) > MAX_REPORTED:
            print(f"  ... and {len(violations) - MAX_REPORTED} more", file=sys.stderr)
        print("  fix: correct the candidate. Never edit the reference, the pin or this comparator to get green.",
              file=sys.stderr)
        return 1

    print(f"compare: {len(ref_mon)} monitor lines and {len(paired)} files identical.")
    return 0


def main(argv):
    if len(argv) != 4:
        return fail_usage("usage: compare-runs.py single <reference-run-dir> <candidate-run-dir>")
    if argv[1] != "single":
        return fail_usage(f"unsupported run mode: {argv[1]}")
    try:
        return compare_runs(argv[2], argv[3])
    except (OSError, ValueError) as error:
        return fail_usage(str(error))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
