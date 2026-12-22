#!/usr/bin/env python3
"""compare-runs.py — compare: a candidate run directory reproduces the reference.

usage: compare-runs.py <reference-run-dir> <candidate-run-dir>

Compared, per the refactor contract in AGENTS.md:
  * monitor statistics: every `%MON` line of output.txt, as exact text, in order;
  * state files: every `*.data` and `*.meta` regular file, byte for byte, and
    both directories must hold the same set of them.

Symlinks are inputs and are skipped. Every other regular file must be a known
log, and the run directory must hold no subdirectory; an unrecognized output is
an error, never a silent skip — extend LOG_PATTERNS, STATE_SUFFIXES or the
directory handling deliberately when a new output type appears.

exit 0  identical      exit 1  the runs differ      exit 2  nothing comparable
"""
import fnmatch
import os
import sys

STDOUT_NAME = "output.txt"
MONITOR_TAG = "%MON"
STATE_SUFFIXES = (".data", ".meta")
# Files a run writes that carry no model state: timings, warnings, debug logs.
LOG_PATTERNS = (STDOUT_NAME, "stderr.txt", "STDERR.*", "STDOUT.*", "*.log", "scratch*", ".gitignore")
MAX_REPORTED = 20


def classify(run_dir):
    """Return (state file names, unrecognized file names) of one run directory."""
    state, unknown = [], []
    for name in sorted(os.listdir(run_dir)):
        path = os.path.join(run_dir, name)
        if os.path.islink(path):
            continue
        if os.path.isdir(path):
            # Output written into a subdirectory (MNC, for one) is not compared
            # yet, so its presence must stop the comparison, not pass through it.
            unknown.append(name + "/")
            continue
        if not os.path.isfile(path):
            continue
        if name.endswith(STATE_SUFFIXES):
            state.append(name)
        elif not any(fnmatch.fnmatchcase(name, pattern) for pattern in LOG_PATTERNS):
            unknown.append(name)
    return state, unknown


def monitor_lines(run_dir):
    path = os.path.join(run_dir, STDOUT_NAME)
    with open(path, encoding="utf-8", errors="replace") as handle:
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


def main(argv):
    if len(argv) != 3:
        return fail_usage("usage: compare-runs.py <reference-run-dir> <candidate-run-dir>")
    ref_dir, cand_dir = argv[1], argv[2]
    for label, run_dir in (("reference", ref_dir), ("candidate", cand_dir)):
        if not os.path.isfile(os.path.join(run_dir, STDOUT_NAME)):
            return fail_usage(f'{label} run has no {STDOUT_NAME}: "{run_dir}"')

    ref_state, ref_unknown = classify(ref_dir)
    cand_state, cand_unknown = classify(cand_dir)
    unknown = sorted(set(ref_unknown) | set(cand_unknown))
    if unknown:
        print("compare: unrecognized output files — extend compare-runs.py, do not ignore them:", file=sys.stderr)
        for name in unknown[:MAX_REPORTED]:
            print(f'  {name}  matches neither STATE_SUFFIXES nor LOG_PATTERNS', file=sys.stderr)
        return 2

    ref_mon, cand_mon = monitor_lines(ref_dir), monitor_lines(cand_dir)
    if not ref_mon:
        return fail_usage(f'reference {STDOUT_NAME} has no "{MONITOR_TAG}" lines — nothing would be compared')
    if not ref_state:
        return fail_usage("reference run has no .data/.meta state files — nothing would be compared")

    violations = []
    if len(ref_mon) != len(cand_mon):
        violations.append(f'{STDOUT_NAME}  monitor line count: expected "{len(ref_mon)}", got "{len(cand_mon)}"')
    for index, (expected, actual) in enumerate(zip(ref_mon, cand_mon), 1):
        if expected != actual:
            violations.append(f'{STDOUT_NAME}  monitor line {index} differs: expected "{expected}", got "{actual}"')
    for name in sorted(set(ref_state) - set(cand_state)):
        violations.append(f"{name}  state file missing from the candidate run")
    for name in sorted(set(cand_state) - set(ref_state)):
        violations.append(f"{name}  state file missing from the reference run")
    for name in sorted(set(ref_state) & set(cand_state)):
        if not same_bytes(os.path.join(ref_dir, name), os.path.join(cand_dir, name)):
            violations.append(f"{name}  state file differs byte-for-byte")

    if violations:
        print(f"compare: candidate does not reproduce the reference ({len(violations)} differences):", file=sys.stderr)
        for line in violations[:MAX_REPORTED]:
            print(f"  {line}", file=sys.stderr)
        if len(violations) > MAX_REPORTED:
            print(f"  ... and {len(violations) - MAX_REPORTED} more", file=sys.stderr)
        print("  fix: correct the candidate. Never edit the reference, the pin or this comparator to get green.",
              file=sys.stderr)
        return 1

    print(f"compare: {len(ref_mon)} monitor lines and {len(ref_state)} state files identical.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
