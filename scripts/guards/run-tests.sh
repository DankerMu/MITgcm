#!/usr/bin/env bash
# test: every C++ unit test (<cxx_root>/test/**/*_test.cpp) builds, runs and passes.
# Each test file becomes its own executable, linked with nothing but its paired
# source: test/<path>/<name>_test.cpp goes with src/<path>/<name>.cpp when that
# exists. Two tests may therefore define the same extern "C" stand-in for a
# Fortran entry point.
set -u
. "$(dirname "$0")/lib.sh"

root=$(constraint stack.cxx_root) || exit 2
exts=$(constraint stack.cxx_source_extensions) || exit 2
standard=$(constraint stack.cxx_standard) || exit 2

sources=$(cxx_sources "$root/src" "$exts")
tests=$(cxx_files "$root/test/*_test.cpp") # git's "*" also matches "/"
if [ -z "$sources$tests" ]; then
  echo "test: no C++ sources under $root/src and no tests under $root/test yet, 0 files checked."
  exit 0
fi
if [ -z "$tests" ]; then
  {
    echo "test: $root/src has C++ sources, but there are no tests:"
    echo "  $root/test: no file ends in _test.cpp"
    echo "  fix: add $root/test/<path>/<name>_test.cpp for $root/src/<path>/<name>.cpp."
  } >&2
  exit 1
fi
compiler="${CXX-c++}"
need_tool test "$compiler" "install a C++ compiler, or name one in CXX"

# Relative paths from the root: a failed CHECK names its file as the compiler got it.
cd "$ROOT" || exit 2
# Outside the repository: what a killed run leaves behind must not reach the other guards.
build=$(mktemp -d "${TMPDIR:-/tmp}/unit-tests.XXXXXX") || exit 2
trap 'rm -rf "$build"' EXIT

files=0
total=0
failures=""
for test in $tests; do
  files=$((files + 1))
  paired="$root/src/${test#"$root/test/"}"
  paired="${paired%_test.cpp}.cpp"
  [ -f "$paired" ] || paired=""
  if ! "$compiler" "-std=$standard" -I "$root/src" -I "$root/test" \
    -o "$build/$files" "$test" ${paired:+"$paired"}; then
    failures="$failures$test: did not compile"$'\n'
    continue
  fi
  "$build/$files" 2>&1 | tee "$build/output"
  status=${PIPESTATUS[0]}
  # LC_ALL=C: in a UTF-8 locale macOS sed stops at a byte that is not valid UTF-8.
  count=$(LC_ALL=C sed -n 's/^\([0-9][0-9]*\) tests, [0-9][0-9]* failed$/\1/p' "$build/output" | tail -1)
  if [ "$status" -ne 0 ]; then
    failures="$failures$test: failed (exit $status)"$'\n'
  elif [ -z "$count" ]; then
    failures="$failures$test: no summary line"$'\n'
  else
    total=$((total + count))
  fi
done

if [ -n "$failures" ]; then
  {
    echo "test: test files that did not pass:"
    printf '%s' "$failures" | indent
    echo "  fix: correct the code or the test; the output above names each failed CHECK."
  } >&2
  exit 1
fi
echo "test: $total tests in $files files, all passed."
