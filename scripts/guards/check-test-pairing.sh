#!/usr/bin/env bash
# test-pairing: every <cxx_root>/src/<path>/<name>.cpp has its unit test
# <cxx_root>/test/<path>/<name>_test.cpp, every such test has a source (.cpp, or
# .hpp for header-only code), and no other .cpp lies under <cxx_root>/test:
# run-tests.sh would neither build nor run it.
set -u
. "$(dirname "$0")/lib.sh"

root=$(constraint stack.cxx_root) || exit 2

# One list, in which both halves of a pair are looked up: a file git ignores must
# not count here when CI will not have it. Listing src/ and test/ on their own
# makes git warn while one of them does not exist.
files=$(cxx_files "$root")

listed() {
  while IFS= read -r line; do
    [ "$line" = "$1" ] && return 0
  done <<< "$files"
  return 1
}

sources=0
tests=0
violations=""
while IFS= read -r f; do
  case "$f" in # "*" also matches "/"
    "$root/src/"*.cpp)
      sources=$((sources + 1))
      name="${f#"$root/src/"}"
      expected="$root/test/${name%.cpp}_test.cpp"
      listed "$expected" ||
        violations="$violations$f: no test, expected $expected"$'\n'
      ;;
    "$root/test/"*_test.cpp)
      tests=$((tests + 1))
      name="${f#"$root/test/"}"
      expected="$root/src/${name%_test.cpp}"
      listed "$expected.cpp" || listed "$expected.hpp" ||
        violations="$violations$f: no source, expected $expected.cpp or $expected.hpp"$'\n'
      ;;
    "$root/test/"*.cpp)
      violations="$violations$f: not a test, its name must end in _test.cpp"$'\n'
      ;;
  esac
done <<EOF
$files
EOF

if [ -n "$violations" ]; then
  {
    echo "test-pairing: C++ sources and unit tests that do not pair up:"
    printf '%s' "$violations" | indent
    echo "  fix: add the missing file, or rename or delete the one left over."
  } >&2
  exit 1
fi
# No violation and no test: then there is no source either.
if [ "$tests" -eq 0 ]; then
  echo "test-pairing: no .cpp files under $root/src or $root/test yet, 0 files checked."
  exit 0
fi
echo "test-pairing: $sources sources and $tests tests checked, all paired."
