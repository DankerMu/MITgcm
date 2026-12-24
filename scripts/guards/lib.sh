# shellcheck shell=bash
# scripts/guards/lib.sh — shared helpers for the guard scripts. Sourced, never run.
# bash 3.2 compatible (macOS default): no mapfile, no associative arrays.
#
# Guard protocol (see AGENTS.md § Enforcement Index):
#   exit 0  checked and clean, with a one-line summary on stdout
#   exit 1  violation: title line, one indented line per violation, a fix hint
#   exit 2  the guard could not run (missing tool, unreadable constraint)

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "guard: not inside a git work tree" >&2
  exit 2
}

# constraint <dotted.path> — print a value from constraints.yaml; exit status 2
# when it is missing. Call as: x=$(constraint a.b) || exit 2
constraint() {
  python3 "$ROOT/scripts/guards/constraint.py" --file "$ROOT/constraints.yaml" "$1"
}

# cxx_files — every tracked or untracked-unignored file under the C++ root that
# exists on disk, one repo-relative path per line (or NUL with -z). Read with
# -z, because git quotes a non-ASCII name otherwise. A tracked deletion is
# normal even with pipefail enabled to detect a failed git ls-files.
cxx_files() {
  local terminator='\n'
  if [ "${2-}" = -z ]; then terminator='\0'; fi
  ( cd "$ROOT" && git ls-files -z -co --exclude-standard -- "$1" ) | while IFS= read -r -d '' f; do
    if [ -f "$ROOT/$f" ]; then printf '%s%b' "$f" "$terminator"; fi
  done
}

# Share the same extension filter with tidy's NUL-delimited input and includes.
cxx_source_pattern() {
  printf '\\.(%s)$' "${1//$'\n'/|}"
}

# cxx_sources <root> <extensions> — cxx_files filtered to the C++ source
# extensions listed in constraints.yaml stack.cxx_source_extensions.
cxx_sources() {
  cxx_files "$1" | grep -E "$(cxx_source_pattern "$2")" || true
}

# need_tool <guard> <tool> <hint> — exit 2 when a required tool is not on PATH.
need_tool() {
  command -v "$2" >/dev/null 2>&1 || {
    echo "$1: required tool \"$2\" not found — $3" >&2
    exit 2
  }
}

# indent — prefix every stdin line with two spaces.
indent() {
  sed 's/^/  /'
}
