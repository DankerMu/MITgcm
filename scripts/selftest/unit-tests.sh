# shellcheck shell=bash disable=SC2154  # tmp, fx and repo_root come from the sourcing script
# scripts/selftest/unit-tests.sh — cases for scripts/guards/run-tests.sh and
# cxx/test/check.hpp: small C++ tests are written, built and run in the fixture.
#
# Sourced by scripts/test-guardrails.sh, not run by hand: uses its $tmp, $fx,
# $repo_root, counters and helpers, and leaves the fixture as it found it.
# Names defined here start with unit_, plus expect_unit.

unset CXX CXXFLAGS GCOV # so that the default tools and flags are what the cases use
ulimit -c 0 # with core dumps on, the abort in U8 leaves a file "core" in the fixture

# expect_unit NAME STATUS TEXTS [VAR=VALUE...] — expect_exact on the script, run
# with these variables set.
expect_unit() {
  expect_exact "unit tests: $1" "$2" "$3" env "${@:4}" bash scripts/guards/run-tests.sh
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

unit_found=$(fixture_status)
mv cxx/test/clean_test.cpp "$tmp/" # the cases empty cxx/test

# ── Without a source file ──────────────────────────────────────
mv cxx/src/clean.cpp "$tmp/clean.cpp"
unit_fresh
expect_unit "U1 no source, no test, no compiler" 0 "0 files checked" CXX=no-such-compiler
expect_accept "unit tests: U1 through make" env CXX=no-such-compiler make -s test

echo "int declared();" > cxx/src/only.hpp
expect_unit "U2 a header in src, no test" 1 "no tests"
rm -f cxx/src/only.hpp

echo "int declared();" > cxx/src/only.tpp
unit_extensions=$(sed -n '/^  cxx_source_extensions: /p' constraints.yaml)
rewrite_constraint '^  cxx_source_extensions: .*$' '  cxx_source_extensions: [cpp, tpp]'
expect_unit "U24 a source with an extension only constraints.yaml names" 1 "no tests"
rewrite_constraint '^  cxx_source_extensions: .*$' "$unit_extensions"
rm -f cxx/src/only.tpp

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
unit_test gone_test.cpp <<< '#error "deleted from disk"'
git add cxx/test/first_test.cpp cxx/test/gone_test.cpp # second_test.cpp stays untracked
rm cxx/test/gone_test.cpp # still in the index, so git lists it
expect_unit "U3 two files pass, two decoys, one deleted file" 0 "=test: 3 tests in 2 files, all passed."
expect_accept "unit tests: U3 the total is the last line" \
  test "$(printf '%s\n' "$out" | tail -1)" = "test: 3 tests in 2 files, all passed."
expect_accept "unit tests: U3 through make" make -s test
git reset --quiet -- cxx/test/first_test.cpp cxx/test/gone_test.cpp

# Neither the test body nor its registration may hide a free function. The
# counter observes order and evaluation across same-named tests in one file.
unit_fresh
cat > cxx/src/order.cpp << 'CPP'
int test_first() { return 7; }
int test_body_first() { return 8; }
int registered_first() { return 9; }
CPP
unit_test order_test.cpp << 'CPP'
int test_first();
int test_body_first();
int registered_first();
static int step = 0;
TEST(first) {
  CHECK(test_first() == 7);
  CHECK(test_body_first() == 8);
  CHECK(registered_first() == 9);
  CHECK(++step == 1);
}
namespace nested {
TEST(first) { CHECK(test_body_first() == 8); CHECK(++step == 2); }
}
TEST(last) { CHECK(++step == 3); }
CPP
unit_test other_test.cpp <<< 'TEST(first) { CHECK(true); }'
expect_unit "U28 same names, source order and single evaluation" 0 "=3 tests, 0 failed
=test: 4 tests in 2 files, all passed."
rm -f cxx/src/order.cpp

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
unit_test c_test.cpp <<< $'#include <cstdlib>\nTEST(exits) { std::exit(0); }'
unit_test d_test.cpp <<< '#error "broken"'
unit_test e_test.cpp <<< "TEST(one) { CHECK(1 == 1); CHECK(2 == 2); } TEST(two) { CHECK(3 == 3); }"
expect_unit "U5 broken, failing, exiting, broken and passing file" 1 "cxx/test/a_test.cpp: did not compile
cxx/test/b_test.cpp: failed (exit 1)
cxx/test/c_test.cpp: no summary line
cxx/test/d_test.cpp: did not compile
=2 tests, 0 failed"
expect_accept "unit tests: U5 one line for each of the four" \
  test "$(printf '%s\n' "$out" | grep -c '^  cxx/test/')" -eq 4

unit_fresh
unit_test empty_test.cpp < /dev/null
expect_unit "U6 no test registered" 1 "=0 tests, 0 failed"

unit_fresh
unit_test broken_test.cpp <<< '#error "broken"'
expect_unit "U7 a file that does not compile" 1 "cxx/test/broken_test.cpp: did not compile"

unit_fresh
echo "int unused() { return 1 }" > cxx/src/typo.cpp
unit_test typo_test.cpp <<< "TEST(passes) { CHECK(1 == 1); }"
expect_unit "U26 a broken paired source the test does not use" 1 "cxx/test/typo_test.cpp: did not compile"
expect_accept "unit tests: U26 no link is attempted after it" test "${out#*typo.o}" = "$out"
rm -f cxx/src/typo.cpp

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
expect_unit "U9 CXX is empty" 2 'required tool "" not found' CXX=

unit_fresh
unit_test before_test.cpp <<< "TEST(before) { CHECK(1 == 1); }"
unit_test exits_test.cpp << 'CPP'
#include <cstdlib>
TEST(exits) { std::exit(0); }
CPP
expect_unit "U17 exit(0) inside a test, after a file that passes" 1 "cxx/test/exits_test.cpp: no summary line"

unit_fresh
unit_quoted=$(printf 'grid_\347\275\221_test.cpp') # git quotes this name
unit_test ascii_test.cpp <<< "TEST(passes) { CHECK(1 == 1); }"
unit_test "$unit_quoted" <<< "TEST(quoted) { CHECK(1 == 2); }"
expect_unit "U19 a failing file with a non-ASCII name" 1 "=cxx/test/$unit_quoted:2: quoted: CHECK(1 == 2) failed"

unit_fresh
unit_test prints_test.cpp <<< 'TEST(prints) { std::printf("step 3"); CHECK(1 == 1); }'
expect_unit "U20 stdout left without a final newline" 0 "=1 tests, 0 failed"

unit_fresh
unit_test byte_test.cpp <<< 'TEST(prints) { std::printf("\xff\n"); CHECK(1 == 1); }'
expect_unit "U21 a byte that is not UTF-8" 0 "=1 tests, 0 failed" LC_ALL=en_US.UTF-8

unit_fresh
unit_test early_test.cpp << 'CPP'
static const bool early = [] { CHECK(1 == 2); return true; }();
TEST(passes) { CHECK(early); }
CPP
expect_unit "U22 a failed CHECK before main" 1 "=cxx/test/early_test.cpp:2: (no test): CHECK(1 == 2) failed
cxx/test/early_test.cpp: failed (exit 134)"

unit_fresh
unit_test late_test.cpp << 'CPP'
static struct Late { ~Late() { CHECK(1 == 2); } } late;
TEST(passes) { CHECK(1 == 1); }
CPP
expect_unit "U23 a failed CHECK after main" 1 "=1 tests, 0 failed
=cxx/test/late_test.cpp:2: (no test): CHECK(1 == 2) failed
cxx/test/late_test.cpp: failed (exit 134)"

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

# Link order is the order of the initialisers here; a glob in C puts table.o first.
unit_fresh
cat > cxx/src/table.cpp << 'CPP'
extern "C" int kernel_();
static int start = kernel_();
int first() { return start; }
CPP
unit_test table_test.cpp << 'CPP'
#include <cstdlib>
static int canned = std::atoi("7");
extern "C" int kernel_() { return canned; }
int first();
TEST(holds) { CHECK(first() == 7); }
CPP
expect_unit "U27 the test is linked before its paired source" 0 "=1 tests, 0 failed" LC_ALL=C
rm -f cxx/src/table.cpp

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

unit_fresh
unit_test deep/rooted_test.cpp <<< "TEST(rooted) { CHECK(1 == 2); }"
mkdir framework && mv cxx/test framework/test
unit_root=$(sed -n '/^  cxx_root: /p' constraints.yaml)
rewrite_constraint '^  cxx_root: .*$' '  cxx_root: "framework"'
expect_unit "U25 another C++ root" 1 "=framework/test/deep/rooted_test.cpp:2: rooted: CHECK(1 == 2) failed"
rewrite_constraint '^  cxx_root: .*$' "$unit_root"
rm -r framework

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
unit_before=$(fixture_status)
export PROBE_REPO="$fx" PROBE_OUT="$tmp/probe"
expect_unit "U13 a passing run looks at the repository" 0 "=2 tests, 0 failed"
expect_accept "unit tests: U13 nothing there during the run" test "$(cat "$PROBE_OUT")" = "$unit_before"
expect_accept "unit tests: U13 nothing there after it" test "$(fixture_status)" = "$unit_before"
expect_unit "U13 a failing run" 1 "=2 tests, 1 failed" UNIT_FAIL=1
expect_accept "unit tests: U13 nothing there after it either" test "$(fixture_status)" = "$unit_before"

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

rm -rf cxx/test && mkdir cxx/test && mv "$tmp/clean_test.cpp" cxx/test/
expect_accept "unit tests: the fixture is as it was" test "$(fixture_status)" = "$unit_found"
