#!/usr/bin/env bash
# genmake2 resolves mods by basename. A glue file can replace a kernel source
# without touching the frozen tree, including names generated at build time.
set -u
# shellcheck source=scripts/guards/lib.sh
. "$(dirname "$0")/lib.sh"
cd "$ROOT" || exit 2
need_tool glue-shadow uv "install uv and re-run"
case "$#:${1-}" in
  0:|1:--staged) ;;
  *) echo "usage: check-glue-shadow.sh [--staged]" >&2; exit 2 ;;
esac
root=$(constraint stack.cxx_root) || exit 2
glue=$(constraint stack.source_layout.fortran_dir) || exit 2
extensions=$(constraint code_canonicality.glue_shadow.extensions) || exit 2

uv run --offline --no-project -- python - "$root" "$glue" "$extensions" "${1-}" <<'PY'
import collections
import os
import pathlib
import subprocess
import sys


def stop(reason):
    print("glue-shadow:", reason, file=sys.stderr)
    sys.exit(2)


def output(label, *command):
    try:
        return subprocess.run(command, stdout=subprocess.PIPE, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        stop(f"cannot run {label}")


def forbidden_origins():
    # Keep all non-port origins, regardless of the order of same-name rows.
    blocked = collections.defaultdict(list)
    data = output("source census", sys.executable, "migration/census.py", "--names")
    if not data or not data.endswith(b"\n"):
        stop("empty or incomplete census name table")
    for row in os.fsdecode(data[:-1]).split("\n"):
        fields = row.split("\t")
        if len(fields) != 3 or fields[2] not in ("0", "1"):
            stop(f"invalid census row: {row!r}")
        name, origin, allowed = fields
        if (not name or "/" in name or "/" not in origin or
                any(part in ("", ".", "..") for part in origin.split("/")) or
                not origin.endswith(("/" + name, ".template"))):
            stop(f"invalid census row: {row!r}")
        if allowed == "0":
            blocked[name].append(origin)
    return blocked


root, glue, extensions, mode = sys.argv[1:]
for directory in (root, glue):
    if "\n" in directory or any(part in ("", ".", "..") for part in directory.split("/")):
        stop("invalid C++ root or Fortran directory in constraints.yaml")
allowed = extensions.split("\n")
if not all(ext.isalnum() for ext in allowed):
    stop("invalid glue_shadow.extensions in constraints.yaml")
suffixes = tuple("." + ext for ext in allowed)

# Include every index entry, even a staged addition later deleted from disk.
# The working-tree check also sees untracked, non-ignored files.
options = [] if mode == "--staged" else ["--others", "--exclude-standard"]
paths = output("git ls-files", "git", "--literal-pathspecs", "ls-files", "-z", "--cached",
               *options, "--", f"{root}/{glue}")
files = sorted(set(os.fsdecode(paths).split("\0")) - {""})
blocked = forbidden_origins() if files else {}
violations = []
for path in files:
    name = pathlib.PurePosixPath(path).name
    if not name.endswith(suffixes):
        violations.append(f"{path}: only " + " and ".join(suffixes) + " files allowed")
    for origin in blocked.get(name, ()):
        violations.append(f"{path} shadows {origin}")
if violations:
    print("glue-shadow: forbidden files in Fortran glue:", file=sys.stderr)
    for problem in violations:
        print(" ", problem, file=sys.stderr)
    print("  fix: remove non-glue files and use names that leave kernel sources intact.", file=sys.stderr)
    sys.exit(1)
print(f"glue-shadow: {len(files)} files checked, all conform.")
PY
