#!/usr/bin/env bash
# test: every C++ unit test (<cxx_root>/test/**/*_test.cpp) builds, runs and passes.
# Each test file becomes its own executable, linked with nothing but its paired
# source: test/<path>/<name>_test.cpp goes with src/<path>/<name>.cpp when that
# exists. Two tests may therefore define the same extern "C" stand-in for a
# Fortran entry point. CXXFLAGS is added to every compile and link command.
#
# usage: run-tests.sh [BUILD]
# Without an argument the build goes to a temporary directory, removed on exit.
# With one it goes into that existing directory and stays: check-coverage.sh reads it.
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
build="${1-}"
if [ -z "$build" ]; then
  build=$(mktemp -d "${TMPDIR:-/tmp}/unit-tests.XXXXXX") || exit 2
  trap 'rm -rf "$build"' EXIT
fi

files=0
total=0
failures=""
for test in $tests; do
  files=$((files + 1))
  paired="$root/src/${test#"$root/test/"}"
  paired="${paired%_test.cpp}.cpp"
  [ -f "$paired" ] || paired=""
  # One object per file, in a directory per test: the compiler writes what it read
  # (-MMD) and what ran (--coverage, from the coverage guard) beside each object.
  mkdir "$build/$files"
  built=yes
  objects=() # in compile order, the test first: a glob's order follows the locale
  for unit in "$test" ${paired:+"$paired"}; do
    object="${unit##*/}"
    object="$build/$files/${object%.cpp}.o"
    objects+=("$object")
    # shellcheck disable=SC2086 # CXXFLAGS is a list of flags
    "$compiler" "-std=$standard" ${CXXFLAGS-} -MMD -I "$root/src" -I "$root/test" \
      -c -o "$object" "$unit" || built=""
  done
  # shellcheck disable=SC2086
  if [ -z "$built" ] || ! "$compiler" ${CXXFLAGS-} -o "$build/$files/test" "${objects[@]}"; then
    failures="$failures$test: did not compile"$'\n'
    continue
  fi
  "$build/$files/test" 2>&1 | tee "$build/output"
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
