# shellcheck shell=bash disable=SC2154  # tmp, fx and repo_root come from the sourcing script
# scripts/selftest/unit-tests.sh — cases for scripts/guards/run-tests.sh and
# cxx/test/check.hpp: small C++ tests are written, built and run in the fixture.
#
# Sourced by scripts/test-guardrails.sh, not run by hand: uses its $tmp, $fx,
# $repo_root, counters and helpers, and leaves the fixture as it found it.
# Names defined here start with unit_, except in expect_unit, which reuses the
# scratch variables of the main script's expect_ helpers.

unset CXX # so that the default compiler is what the cases use
ulimit -c 0 # with core dumps on, the abort in U8 leaves a file "core" in the fixture

# expect_unit NAME STATUS TEXTS [VAR=VALUE...] — the script must exit with STATUS
# and print every line of TEXTS: as a whole line after "=", else as a substring.
expect_unit() {
  name="unit tests: $1" want_rc="$2" texts="$3"
  shift 3
  out=$(env "$@" bash scripts/guards/run-tests.sh 2>&1)
  rc=$?
  why=""
  [ "$rc" -eq "$want_rc" ] || why="exit $rc, expected $want_rc"
  while IFS= read -r text; do
    case "$text" in
      =*) printf '%s\n' "$out" | grep -xF -- "${text#=}" ;;
      *) printf '%s\n' "$out" | grep -F -- "$text" ;;
    esac > /dev/null || why="$why; missing \"$text\""
  done <<< "$texts"
  if [ -z "$why" ]; then
    echo "PASS  $name (exit $rc)"
    pass=$((pass + 1))
  else
    echo "FAIL  $name — ${why#; }:"
    printf '%s\n' "$out" | sed 's/^/        /'
    fail=$((fail + 1))
  fi
}

# unit_fresh — cxx/test holds the real header alone.
unit_fresh() {
  rm -rf cxx/test && mkdir -p cxx/test && cp "$repo_root/cxx/test/check.hpp" cxx/test/
}

# unit_test PATH — write cxx/test/PATH: the include on line 1, stdin from line 2.
unit_test() {
  mkdir -p "$(dirname "cxx/test/$1")"
  { echo '#include "check.hpp"' && cat; } > "cxx/test/$1"
}

unit_status() {
  git -C "$fx" status --porcelain --untracked-files=all --ignored
}

unit_found=$(unit_status)

# ── Without a source file ──────────────────────────────────────
mv cxx/src/clean.cpp "$tmp/clean.cpp"
unit_fresh
expect_unit "U1 no source, no test, no compiler" 0 "0 files checked" CXX=no-such-compiler
expect_accept "unit tests: U1 through make" env CXX=no-such-compiler make -s test

echo "int declared();" > cxx/src/only.hpp
expect_unit "U2 a header in src, no test" 1 "no tests"
rm -f cxx/src/only.hpp

unit_test alone_test.cpp <<< "TEST(alone) { CHECK(1 == 2); }"
expect_unit "U16 a failing test, no source" 1 "=cxx/test/alone_test.cpp:2: alone: CHECK(1 == 2) failed"
mv "$tmp/clean.cpp" cxx/src/clean.cpp

# ── Outcomes ───────────────────────────────────────────────────
unit_fresh
unit_test first_test.cpp << 'CPP'
TEST(adds) {
  CHECK(1 + 1 == 2);
  CHECK(2 + 2 == 4);
}
TEST(subtracts) { CHECK(2 - 1 == 1); }
CPP
unit_test second_test.cpp <<< "TEST(multiplies) { CHECK(2 * 2 == 4); CHECK(2 * 3 == 6); }"
unit_test decoy.cpp <<< '#error "not a test"'
unit_test core/ignored_test.cpp <<< '#error "ignored by git"'
expect_unit "U3 two files pass, two decoys" 0 "=test: 3 tests in 2 files, all passed."
expect_accept "unit tests: U3 the total is the last line" \
  test "$(printf '%s\n' "$out" | tail -1)" = "test: 3 tests in 2 files, all passed."
expect_accept "unit tests: U3 through make" make -s test

unit_fresh
unit_test fails_test.cpp << 'CPP'
TEST(reports) {
  CHECK(1 + 1 == 3);
  CHECK(2 + 2 == 5);
}
TEST(passes) { CHECK(1 == 1); }
TEST(still_runs) { CHECK(3 + 3 == 7); }
CPP
expect_unit "U4 failed CHECKs before and after a passing test" 1 "=cxx/test/fails_test.cpp:3: reports: CHECK(1 + 1 == 3) failed
=cxx/test/fails_test.cpp:4: reports: CHECK(2 + 2 == 5) failed
=cxx/test/fails_test.cpp:7: still_runs: CHECK(3 + 3 == 7) failed
=3 tests, 2 failed
cxx/test/fails_test.cpp: failed (exit 1)"
expect_reject "unit tests: U4 through make" "cxx/test/fails_test.cpp: failed (exit 1)" make -s test

unit_fresh
unit_test a_test.cpp <<< '#error "broken"'
unit_test b_test.cpp <<< "TEST(fails) { CHECK(1 == 1); CHECK(1 == 2); }"
unit_test c_test.cpp <<< "TEST(one) { CHECK(1 == 1); CHECK(2 == 2); } TEST(two) { CHECK(3 == 3); }"
expect_unit "U5 broken, failing and passing file" 1 "cxx/test/a_test.cpp: did not compile
cxx/test/b_test.cpp: failed (exit 1)
=2 tests, 0 failed"
expect_accept "unit tests: U5 one line for each of the two" \
  test "$(printf '%s\n' "$out" | grep -c '^  cxx/test/')" -eq 2

unit_fresh
unit_test empty_test.cpp < /dev/null
expect_unit "U6 no test registered" 1 "=0 tests, 0 failed"

unit_fresh
unit_test broken_test.cpp <<< '#error "broken"'
expect_unit "U7 a file that does not compile" 1 "cxx/test/broken_test.cpp: did not compile"

unit_fresh
unit_test aborts_test.cpp << 'CPP'
#include <cstdlib>
TEST(aborts) {
  CHECK(1 == 2);
  std::abort();
}
CPP
expect_unit "U8 abort after a failed CHECK" 1 "=cxx/test/aborts_test.cpp:4: aborts: CHECK(1 == 2) failed
cxx/test/aborts_test.cpp: failed (exit 134)"
expect_unit "U9 no compiler" 2 'required tool "no-such-compiler" not found' CXX=no-such-compiler

unit_fresh
unit_test before_test.cpp <<< "TEST(before) { CHECK(1 == 1); }"
unit_test exits_test.cpp << 'CPP'
#include <cstdlib>
TEST(exits) { std::exit(0); }
CPP
expect_unit "U17 exit(0) inside a test, after a file that passes" 1 "cxx/test/exits_test.cpp: no summary line"

# ── What is built, and how ─────────────────────────────────────
unit_fresh
echo "int advance(int step);" > cxx/src/stepper.hpp
cat > cxx/src/stepper.cpp << 'CPP'
#include "stepper.hpp"
extern "C" int kernel_(int step);
int advance(int step) { return kernel_(step) + 1; }
CPP
unit_test stepper_test.cpp << 'CPP'
#include "stepper.hpp"
static int calls = 0;
extern "C" int kernel_(int step) {
  ++calls;
  return step;
}
TEST(advances) {
  CHECK(advance(1) == 2);
  CHECK(calls == 1);
}
CPP
expect_unit "U10 paired source on a replaced extern C function" 0 "=1 tests, 0 failed"
rm -f cxx/src/stepper.hpp cxx/src/stepper.cpp

unit_fresh
unit_test one_test.cpp <<< 'extern "C" int kernel_() { return 1; } TEST(one) { CHECK(kernel_() == 1); }'
unit_test two_test.cpp <<< 'extern "C" int kernel_() { return 2; } TEST(two) { CHECK(kernel_() == 2); }'
expect_unit "U11 two files define one extern C name" 0 "=test: 2 tests in 2 files, all passed."

unit_fresh
unit_test standard_test.cpp << 'CPP'
#if __cplusplus < 201703L
#error "needs C++17"
#endif
TEST(standard) { CHECK(true); }
CPP
expect_unit "U12 built as c++17" 0 "=1 tests, 0 failed"
unit_standard=$(sed -n '/^  cxx_standard: /p' constraints.yaml)
rewrite_constraint '^  cxx_standard: .*$' '  cxx_standard: "c++11"'
expect_unit "U12 built as c++11" 1 "needs C++17"
rewrite_constraint '^  cxx_standard: .*$' "$unit_standard"

unit_fresh
unit_test deep/nested_test.cpp <<< "TEST(nested) { CHECK(1 == 2); }"
expect_unit "U14 a failing test in a subdirectory" 1 "=cxx/test/deep/nested_test.cpp:2: nested: CHECK(1 == 2) failed"

unit_fresh
mkdir cxx/src/deep && echo "int paired() { return 7; }" > cxx/src/deep/pair.cpp
unit_test deep/pair_test.cpp <<< "int paired(); TEST(pair) { CHECK(paired() == 7); }"
expect_unit "U15 paired source in the same subdirectory" 0 "=1 tests, 0 failed"
rm -r cxx/src/deep

# ── What a run leaves behind ───────────────────────────────────
# UNIT_FAIL makes the same file fail, so both runs see the same repository.
unit_fresh
unit_test probe_test.cpp << 'CPP'
#include <cstdlib>
TEST(probe) {
  CHECK(std::system("git -C \"$PROBE_REPO\" status --porcelain --untracked-files=all --ignored"
                    " > \"$PROBE_OUT\"") == 0);
}
TEST(wanted) { CHECK(std::getenv("UNIT_FAIL") == nullptr); }
CPP
unit_before=$(unit_status)
export PROBE_REPO="$fx" PROBE_OUT="$tmp/probe"
expect_unit "U13 a passing run looks at the repository" 0 "=2 tests, 0 failed"
expect_accept "unit tests: U13 nothing there during the run" test "$(cat "$PROBE_OUT")" = "$unit_before"
expect_accept "unit tests: U13 nothing there after it" test "$(unit_status)" = "$unit_before"
expect_unit "U13 a failing run" 1 "=2 tests, 1 failed" UNIT_FAIL=1
expect_accept "unit tests: U13 nothing there after it either" test "$(unit_status)" = "$unit_before"

unit_fresh
unit_test tmpdir_test.cpp << 'CPP'
#include <cstdlib>
TEST(used) { CHECK(std::system("ls -A \"$TMPDIR\" | grep -q .") == 0); }
TEST(wanted) { CHECK(std::getenv("UNIT_FAIL") == nullptr); }
CPP
unit_tmpdir="$tmp/unit-tmpdir"
mkdir "$unit_tmpdir"
expect_unit "U18 a passing run builds in TMPDIR" 0 "=2 tests, 0 failed" TMPDIR="$unit_tmpdir"
expect_accept "unit tests: U18 TMPDIR is empty after it" test -z "$(ls -A "$unit_tmpdir")"
expect_unit "U18 a failing run" 1 "=2 tests, 1 failed" TMPDIR="$unit_tmpdir" UNIT_FAIL=1
expect_accept "unit tests: U18 TMPDIR is empty after it too" test -z "$(ls -A "$unit_tmpdir")"

rm -rf cxx/test
expect_accept "unit tests: the fixture is as it was" test "$(unit_status)" = "$unit_found"
