#!/usr/bin/env python3
"""Print the C++ sources that fall short of the line-coverage minimum.

usage: coverage-verdict.py BUILD MINIMUM < sources

BUILD holds summary.json (gcovr's JSON summary) and, below it, the *.d files the
compiler wrote: together they name every file a unit test's build read. Sources
come on stdin, one repository-relative path per line. A source that no build
read counts as 0%; one that was read and has no line to run has nothing to miss.
Exits non-zero, with nothing judged, when gcovr saw no line of a test that ran.
"""
import json
import os
import pathlib
import sys


def prerequisites(rule):
    """The files a dependency file names after "object: ", split on white space only."""
    return [os.path.relpath(name) for name in rule.replace("\\\n", " ").partition(": ")[2].split()]


def main():
    build, minimum = pathlib.Path(sys.argv[1]), int(sys.argv[2])
    sources = sys.stdin.read().splitlines()
    summary = json.loads((build / "summary.json").read_text(encoding="utf-8"))
    lines = {entry["filename"]: (entry["line_covered"], entry["line_total"]) for entry in summary["files"]}
    read = set()
    for path in sorted(build.rglob("*.d")):
        names = prerequisites(path.read_text(encoding="utf-8", errors="surrogateescape"))
        read.update(names)
        # The first name is the file that was compiled. One that is not a source
        # is a test, and a test that ran has lines: silence means gcov failed.
        if names[0] not in sources and not lines.get(names[0], (0, 0))[1]:
            sys.exit(f"coverage: gcovr saw no line of {names[0]}, a test that ran: gcov does not match the compiler.")
    for source in sources:
        if source not in read:
            print(f"{source}: 0% (in no test's build)")
            continue
        covered, total = lines.get(source, (0, 0))
        if total and 100 * covered // total < minimum:
            print(f"{source}: {100 * covered // total}% ({covered} of {total} lines)")


if __name__ == "__main__":
    main()
