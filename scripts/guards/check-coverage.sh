#!/usr/bin/env bash
# coverage: every C++ source under <cxx_root>/src is read by a unit test's build,
# and at least testing.min_line_coverage percent of its lines run in the tests.
set -u
. "$(dirname "$0")/lib.sh"

root=$(constraint stack.cxx_root) || exit 2
exts=$(constraint stack.cxx_source_extensions) || exit 2
minimum=$(constraint testing.min_line_coverage.value) || exit 2
version=$(constraint stack.tools.gcovr) || exit 2

sources=$(cxx_sources "$root/src" "$exts")
if [ -z "$sources" ]; then
  echo "coverage: no C++ sources under $root/src yet, 0 files checked."
  exit 0
fi
need_tool coverage uvx "install uv (https://docs.astral.sh/uv/), then re-run"

# Outside the repository, as the unit-test build is.
build=$(mktemp -d "${TMPDIR:-/tmp}/coverage.XXXXXX") || exit 2
trap 'rm -rf "$build"' EXIT
CXXFLAGS="${CXXFLAGS-} --coverage" bash "$(dirname "$0")/run-tests.sh" "$build" || {
  status=$?
  echo "coverage: the unit tests did not pass, nothing was measured." >&2
  exit "$status"
}

cd "$ROOT" || exit 2
# No marker in a source and no gcovr settings in the repository (gcovr.cfg, gcovr.toml,
# pyproject.toml) may take lines or files out of the measurement.
report=$(uvx --quiet "gcovr==$version" --config /dev/null --root . --no-markers \
  --json-summary "$build/summary.json" "$build" 2>&1) || {
  { echo "coverage: gcovr could not read the build:"
    printf '%s\n' "$report" | indent; } >&2
  exit 2
}
short=$(printf '%s\n' "$sources" |
  python3 scripts/guards/coverage-verdict.py "$build" "$minimum") || exit 2
if [ -n "$short" ]; then
  { echo "coverage: C++ sources below $minimum% line coverage:"
    printf '%s\n' "$short" | indent
    echo "  fix: test the lines that never ran; a source in no test's build needs a test that reads it."; } >&2
  exit 1
fi
echo "coverage: $(printf '%s\n' "$sources" | wc -l | tr -d ' ') files checked, all at least $minimum% line coverage."
