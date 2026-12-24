# shellcheck shell=bash disable=SC2154  # tmp, fx, repo_root and out come from the sourcing script
# scripts/selftest/coverage.sh — cases for scripts/guards/check-coverage.sh and
# coverage-verdict.py: small C++ trees are built, run and measured in the fixture.
#
# Sourced by scripts/test-guardrails.sh, not run by hand: uses its $tmp, $fx,
# $repo_root and helpers, and leaves the fixture as it found it.
# Names defined here start with coverage_, plus expect_coverage.

# expect_coverage NAME STATUS TEXTS [VAR=VALUE...] — expect_exact on the guard,
# run with these variables set and a TMPDIR of this section's own.
expect_coverage() {
  expect_exact "coverage: $1" "$2" "$3" \
    env TMPDIR="$coverage_tmpdir" "${@:4}" bash scripts/guards/check-coverage.sh
}

# expect_coverage_short NAME COUNT — the last run named COUNT sources, no more.
expect_coverage_short() {
  expect_accept "coverage: $1" \
    test "$(printf '%s\n' "$out" | grep '^  ' | grep -cv '^  fix: ')" -eq "$2"
}

# coverage_big RUN SKIP [SUFFIX] — a function with RUN lines its test runs and SKIP
# lines it does not, each of those ending in SUFFIX. The two compilers count one line
# apart, so the numbers are large enough for both to give the same percentage.
coverage_big() {
  {
    printf 'int big(int n) {\n  int s = 0;\n  if (n > 0) {\n'
    repeat_lines "$1" "    s += 1;"
    echo "  } else {"
    repeat_lines "$2" "    s -= 1;${3-}"
    printf '  }\n  return s;\n}\n'
  } > cxx/src/big.cpp
}

# coverage_tree RUN SKIP — six sources: declarations only, a paired source, a header
# included through "..", big.cpp, a table without code, and a header whose name git quotes.
# The last file grid_test.cpp reads is a test header without a line to run: only the
# first name in a dependency file is sure to have lines.
coverage_tree() {
  rm -rf cxx/src cxx/test && mkdir -p cxx/src/a cxx/test/a
  cp "$repo_root/cxx/test/check.hpp" cxx/test/
  echo "int pick(int n);" > cxx/src/x.hpp
  printf '#include "x.hpp"\nint pick(int n) {\n  return n + 1;\n}\n' > cxx/src/x.cpp
  coverage_test x '#include "x.hpp"' "pick(1) == 2"
  echo "inline int twice(int n) { return 2 * n; }" > cxx/src/a/grid.hpp
  echo "int declared(int n);" > cxx/test/a/declared.hpp
  coverage_test a/grid $'#include "../../src/a/grid.hpp"\n#include "declared.hpp"' "twice(2) == 4"
  coverage_big "$1" "$2"
  coverage_test big "int big(int n);" "big(1) > 0"
  echo "extern const int table[2]; const int table[2] = {1, 2};" > cxx/src/data.cpp
  coverage_test data "extern const int table[2];" "table[1] == 2"
  echo "inline int half(int n) { return n / 2; }" > "cxx/src/$coverage_quoted.hpp"
  coverage_test "$coverage_quoted" "#include \"$coverage_quoted.hpp\"" "half(4) == 2"
}

# coverage_test NAME DECLARATION CONDITION — cxx/test/NAME_test.cpp checks CONDITION,
# with DECLARATION on the line above the test.
coverage_test() {
  printf '#include "check.hpp"\n%s\nTEST(holds) { CHECK(%s); }\n' "$2" "$3" > "cxx/test/$1_test.cpp"
}

coverage_found=$(fixture_status)
coverage_tmpdir="$tmp/coverage-tmpdir"
coverage_quoted=$(printf '\347\275\221')
coverage_unmeasured="coverage: the unit tests did not pass, nothing was measured."
mkdir "$coverage_tmpdir"
mv cxx/src/clean.cpp cxx/test/clean_test.cpp "$tmp/"

# ── Without a source file ──────────────────────────────────────
mkdir -p cxx/test && cp "$repo_root/cxx/test/check.hpp" cxx/test/
echo "not C++" > cxx/src/note.txt
coverage_test alone "" "1 == 2"
coverage_empty="coverage: no C++ sources under cxx/src yet, 0 files checked."
expect_coverage "C1 no source, no tool" 0 "=$coverage_empty" CXX=no-such-compiler PATH=/usr/bin:/bin
expect_accept "coverage: C1 prints that line alone" test "$out" = "$coverage_empty"
expect_exact "coverage: C2 C1 through make" 0 "=$coverage_empty" \
  env TMPDIR="$coverage_tmpdir" CXX=no-such-compiler PATH=/usr/bin:/bin make -s coverage

# ── Outcomes ───────────────────────────────────────────────────
coverage_tree 800 200
coverage_passed="coverage: 6 files checked, all at least 80% line coverage."
expect_coverage "C3 80%, sources without code, .. and a non-ASCII name" 0 "=$coverage_passed
=test: 5 tests in 5 files, all passed."
expect_exact "coverage: C16 C3 from a subdirectory" 0 "=$coverage_passed" \
  env TMPDIR="$coverage_tmpdir" bash -c 'cd cxx && bash ../scripts/guards/check-coverage.sh'
expect_coverage "C8 no compiler" 2 'required tool "no-such-compiler" not found' CXX=no-such-compiler
expect_coverage "C9 gcov reports nothing" 2 "coverage: gcovr saw no line of" GCOV=true
expect_coverage "C10 gcov fails" 2 "=coverage: gcovr could not read the build:" GCOV=false
expect_coverage "C11 no uvx" 2 'required tool "uvx"' PATH=/usr/bin:/bin

echo "int untested() { return 1; }" > cxx/src/untested.cpp
echo "inline int lonely() { return 1; }" > cxx/src/lonely.hpp
expect_coverage "C6 a source and a header in no test's build" 1 \
  "=  cxx/src/untested.cpp: 0% (in no test's build)
=  cxx/src/lonely.hpp: 0% (in no test's build)"
expect_coverage_short "C6 names those two alone" 2
rm cxx/src/untested.cpp cxx/src/lonely.hpp

coverage_test fails "" "1 == 2"
expect_coverage "C7 a failing test" 1 "=cxx/test/fails_test.cpp:3: holds: CHECK(1 == 2) failed
=$coverage_unmeasured"
expect_accept "coverage: C7 that line is the last" \
  test "$(printf '%s\n' "$out" | tail -1)" = "$coverage_unmeasured"
rm cxx/test/fails_test.cpp

printf '#ifdef WIDE\nint wide(int n) {\n  n += 1;\n  n += 2;\n  return n;\n}\n#endif\n' >> cxx/src/x.cpp
expect_coverage "C13 an untested function switched off" 0 "all at least 80% line coverage."
expect_coverage "C13 switched on through CXXFLAGS" 1 "  cxx/src/x.cpp: " CXXFLAGS=-DWIDE
expect_coverage_short "C13 names that file alone" 1

coverage_tree 795 205
expect_coverage "C4 79%" 1 "=coverage: C++ sources below 80% line coverage:
  cxx/src/big.cpp: 79% (
  fix: "
expect_coverage_short "C4 names that file alone" 1
expect_reject "coverage: C5 C4 through make" "cxx/src/big.cpp: 79%" \
  env TMPDIR="$coverage_tmpdir" make -s coverage
echo "exclude = cxx/src/big.cpp" > gcovr.cfg
expect_coverage "C15 a gcovr.cfg that excludes the file" 1 "  cxx/src/big.cpp: 79% ("
rm gcovr.cfg
coverage_big 795 205 " // GCOVR_EXCL_LINE"
expect_coverage "C12 exclusion markers on the lines that never ran" 1 "  cxx/src/big.cpp: 79% ("

# ── Where the runs build and what they leave behind ────────────
coverage_test where "#include <cstdlib>" 'std::system("ls -A \"$TMPDIR\" | grep -q .") == 0'
expect_coverage "C14 the build is in TMPDIR" 1 "  cxx/src/big.cpp: 79% ("
rm -rf cxx/src cxx/test && mkdir cxx/src cxx/test
mv "$tmp/clean.cpp" cxx/src/
mv "$tmp/clean_test.cpp" cxx/test/
expect_accept "coverage: C14 the fixture is as it was" test "$(fixture_status)" = "$coverage_found"
expect_accept "coverage: C14 TMPDIR is empty" test -z "$(ls -A "$coverage_tmpdir")"
