# shellcheck shell=bash disable=SC2154  # tmp and out come from the sourcing script
# scripts/selftest/test-pairing.sh — cases for scripts/guards/check-test-pairing.sh.
#
# Sourced by scripts/test-guardrails.sh, not run by hand: uses its $tmp, $out and
# helpers, and leaves the fixture as it found it. Names defined here start with
# pairing_, plus expect_pairing. The guard is run directly, because make turns
# its exit 1 into 2; T10 goes through make. T14 (the fixture itself stays legal) is
# held by the `make -s check` cases of the main script and the last case of
# unit-tests.sh.

# pairing_tree FILE... — these files, one comment line each, and no others.
pairing_tree() {
  rm -rf cxx/src cxx/test && mkdir -p cxx/src cxx/test
  for pairing_file in "$@"; do
    mkdir -p "$(dirname "$pairing_file")" && echo "// fixture" > "$pairing_file"
  done
}

expect_pairing() {
  expect_exact "test pairing: $1" "$2" "$3" bash scripts/guards/check-test-pairing.sh
}

# pairing_lines NAME COUNT — the last output holds exactly COUNT violations.
pairing_lines() {
  expect_accept "test pairing: $1" test "$(printf '%s\n' "$out" | grep -c '^  [a-z]*/')" -eq "$2"
}

pairing_found=$(fixture_status)
mv cxx/src/clean.cpp cxx/test/clean_test.cpp "$tmp/"

pairing_tree cxx/src/only.hpp cxx/test/check.hpp cxx/other/src/x.cpp cxx/other/test/y_test.cpp \
  cxx/src_gen/x.cpp cxx/test_support/y_test.cpp cxx/test_support/z.cpp
expect_pairing "T1 no .cpp in src or test, only headers and another directory" 0 "0 files checked"
expect_accept "test pairing: T1 and prints nothing else" test "$(printf '%s\n' "$out" | grep -c '')" -eq 1
rm -r cxx/other cxx/src_gen cxx/test_support

pairing_tree cxx/src/one.cpp cxx/src/one.hpp cxx/src/two_test_kit.cpp cxx/src/alone.hpp \
  cxx/test/one_test.cpp cxx/test/two_test_kit_test.cpp cxx/test/check.hpp \
  cxx/src/one.cpp.in cxx/test/one_test.cpp.in
pairing_summary="=test-pairing: 2 sources and 2 tests checked, all paired."
expect_pairing "T2 two pairs, a header on each side" 0 "$pairing_summary"
expect_exact "test pairing: T10 two pairs through make" 0 "$pairing_summary" make -s test-pairing

pairing_tree cxx/src/print.cpp
pairing_line="  cxx/src/print.cpp: no test, expected cxx/test/print_test.cpp"
expect_pairing "T3 a source without a test, untracked" 1 "=$pairing_line"
expect_reject "test pairing: T10 make check" "$pairing_line" make -s check
expect_reject "test pairing: T10 make precommit" "$pairing_line" make -s precommit
git add cxx/src/print.cpp
expect_pairing "T3 a source without a test, tracked" 1 "=$pairing_line"
git reset --quiet -- cxx/src/print.cpp
echo "// fixture" > cxx/src/print.hpp
expect_pairing "T3 a source's own header cannot replace its test" 1 "=$pairing_line"

pairing_tree cxx/test/print_test.cpp
pairing_line="  cxx/test/print_test.cpp: no source, expected cxx/src/print.cpp or cxx/src/print.hpp"
expect_pairing "T4 a test without a source" 1 "=$pairing_line"
echo "// fixture" > cxx/test/print.hpp
expect_pairing "T4 a header under test cannot replace a source" 1 "=$pairing_line"

pairing_tree cxx/src/only.hpp cxx/test/only_test.cpp
expect_pairing "T5 a test paired with a header" 0 "=test-pairing: 0 sources and 1 tests checked, all paired."

pairing_tree cxx/src/a/src/x.cpp cxx/test/a/src/x_test.cpp cxx/src/a/test/y.cpp cxx/test/a/test/y_test.cpp
expect_pairing "T6 two pairs in subdirectories" 0 "=test-pairing: 2 sources and 2 tests checked, all paired."

pairing_tree cxx/src/a/x.cpp cxx/test/x_test.cpp
expect_pairing "T7 the same name in different directories" 1 \
  "=  cxx/src/a/x.cpp: no test, expected cxx/test/a/x_test.cpp
=  cxx/test/x_test.cpp: no source, expected cxx/src/x.cpp or cxx/src/x.hpp"

pairing_tree cxx/src/one.cpp cxx/test/one_test.cpp cxx/test/helper.cpp
pairing_line="  cxx/test/helper.cpp: not a test, its name must end in _test.cpp"
expect_pairing "T8 a .cpp that is not a test, beside a pair" 1 "=$pairing_line"
echo "// fixture" > cxx/test/helper.hpp
expect_pairing "T8 a helper with its own header is still not a test" 1 "=$pairing_line"

pairing_tree cxx/src/two.cpp cxx/test/two_test.cpp cxx/test/two.cpp
expect_pairing "T17 a .cpp named like a paired source is not a test" 1 \
  "=  cxx/test/two.cpp: not a test, its name must end in _test.cpp"

# two_test.cpp.cpp begins with the name two.cpp needs: only the exact name counts.
pairing_tree cxx/src/one.cpp cxx/src/two.cpp cxx/test/a/b/p_test.cpp cxx/test/q_test.cpp \
  cxx/test/a/b/smoketest.cpp cxx/test/two_test.cpp.cpp cxx/test/one_test.hpp
expect_pairing "T9 two violations of each kind" 1 \
  "=  cxx/src/one.cpp: no test, expected cxx/test/one_test.cpp
=  cxx/src/two.cpp: no test, expected cxx/test/two_test.cpp
=  cxx/test/a/b/p_test.cpp: no source, expected cxx/src/a/b/p.cpp or cxx/src/a/b/p.hpp
=  cxx/test/q_test.cpp: no source, expected cxx/src/q.cpp or cxx/src/q.hpp
=  cxx/test/a/b/smoketest.cpp: not a test, its name must end in _test.cpp
=  cxx/test/two_test.cpp.cpp: not a test, its name must end in _test.cpp"
pairing_lines "T9 one line for each of the six" 6

pairing_tree cxx/src/gone.cpp cxx/test/gone_test.cpp
git add cxx/test/gone_test.cpp
rm cxx/test/gone_test.cpp # still in the index, so git lists it
expect_pairing "T11 a tracked test deleted from disk" 1 \
  "=  cxx/src/gone.cpp: no test, expected cxx/test/gone_test.cpp"
git reset --quiet -- cxx/test/gone_test.cpp

pairing_quoted=$(printf 'grid_\347\275\221') # git quotes this name
pairing_tree "cxx/src/$pairing_quoted.cpp"
expect_pairing "T12 a source with a non-ASCII name" 1 \
  "=  cxx/src/$pairing_quoted.cpp: no test, expected cxx/test/${pairing_quoted}_test.cpp"

# The header pair must be found under the other root too.
pairing_tree framework/src/x.cpp framework/test/y_test.cpp framework/test/helper.cpp \
  framework/src/a/only.hpp framework/test/a/only_test.cpp
pairing_root=$(sed -n '/^  cxx_root: /p' constraints.yaml)
rewrite_constraint '^  cxx_root: .*$' '  cxx_root: "framework"'
expect_pairing "T13 another C++ root" 1 \
  "=  framework/src/x.cpp: no test, expected framework/test/x_test.cpp
=  framework/test/y_test.cpp: no source, expected framework/src/y.cpp or framework/src/y.hpp
=  framework/test/helper.cpp: not a test, its name must end in _test.cpp"
pairing_lines "T13 the header pair is not reported" 3
rewrite_constraint '^  cxx_root: .*$' "$pairing_root"
rm -r framework

pairing_tree cxx/test/helper.cpp
expect_pairing "T15 a .cpp that is not a test, alone" 1 \
  "=  cxx/test/helper.cpp: not a test, its name must end in _test.cpp"

# A lookup on disk goes red only where the disk ignores case, as on macOS.
pairing_tree cxx/src/Print.cpp cxx/test/print_test.cpp
expect_pairing "T16 names that differ only in case" 1 \
  "=  cxx/src/Print.cpp: no test, expected cxx/test/Print_test.cpp
=  cxx/test/print_test.cpp: no source, expected cxx/src/print.cpp or cxx/src/print.hpp"

pairing_tree
mv "$tmp/clean.cpp" cxx/src/
mv "$tmp/clean_test.cpp" cxx/test/
expect_accept "test pairing: the fixture is as it was" test "$(fixture_status)" = "$pairing_found"
