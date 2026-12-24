# shellcheck shell=bash disable=SC2154  # sourced by scripts/test-guardrails.sh
# This copy can commit a rename without changing the pin or history of the
# fixture used by the remaining tests. Run the hook directly for exit 1 vs 2.
cp -R "$fx" "$tmp/layout" && cd "$tmp/layout" || exit 1
layout_hook=.git-hooks/check-naming.sh
expect_exact "layout: empty index diff" 0 "0 paths checked" bash "$layout_hook"
expect_exact "layout: C++ sources and headers, nested tests, unrelated files" 0 "6 paths checked" \
  bash "$layout_hook" cxx/src/print.cpp cxx/src/io/grid_2d.hpp cxx/test/check.hpp \
  cxx/test/io/grid_2d_test.cpp cxx/src/io/xy2.cpp scripts/guide.md
expect_exact "layout: Fortran names follow their routines, upstream keeps its names" 0 "4 paths checked" \
  bash "$layout_hook" cxx/fortran/foo.F cxx/fortran/foo.h cxx/fortran/CallEE.F90 cxx/fortran/SIZE.h \
  pkg/demo/demo.F tools/Example.cc pkg/cost/cost_final.F
expect_exact "layout: relative paths and embedded dots" 0 "3 paths checked" \
  bash "$layout_hook" ./cxx/src/print.cpp ./cxx/fortran/foo.F ./pkg/demo/demo.F notes/a..b.md
for layout_file in pkg/../scripts/helper.cpp cxx/src/../../scripts/helper.cpp \
    cxx/fortran/../../scripts/helper.F ../outside.md pkg/..; do
  expect_exact "layout: reject parent component in $layout_file" 1 \
    "$layout_file  parent directory component (..)" bash "$layout_hook" "$layout_file"
done

# Two C++ files stay present to exercise the real tools, including the writer.
mkdir -p cxx/fortran
cat > cxx/fortran/foo.h <<'F'
C     Header shared by the fixed-form routines.
      INTEGER nTiles
      COMMON /GRID_SIZE/ nTiles
F
cp cxx/fortran/foo.h "$tmp/layout.h" || exit 1
expect_exact "layout: format excludes fixed-form .h" 0 "format: 2 files checked" make -s fmt-check
expect_exact "layout: static excludes fixed-form .h" 0 "static: 2 files checked" make -s static
expect_exact "layout: complexity, duplicates and dead code exclude .h" 0 "complexity: 2 files checked
duplicates: 2 files checked
dead-code: 2 files checked" make -s complexity anti-drift
expect_accept "layout: make fmt completes with a Fortran header" make -s fmt
expect_accept "layout: make fmt preserves every .h byte" cmp "$tmp/layout.h" cxx/fortran/foo.h
repeat_lines 801 "C     filler" > cxx/fortran/foo.h
expect_reject "layout: size still checks .h" "cxx/fortran/foo.h  801 lines exceeds" make -s size

touch cxx/src/print.cpp cxx/fortran/foo.F pkg/demo/demo.F
git add cxx/src/print.cpp cxx/fortran/foo.h cxx/fortran/foo.F pkg/demo/demo.F || exit 1
expect_exact "layout: staged C++, Fortran and upstream" 0 "3 paths checked" make -s naming-staged
git mv pkg/demo/pkgdemo.F scripts/Renamed.cpp || exit 1
expect_exact "layout: staged rename to a fork path" 1 "scripts/Renamed.cpp" bash "$layout_hook"
git commit --quiet -m "test(guards): rename an upstream file in the fixture" || exit 1
expect_exact "layout: rename committed since pin" 1 "scripts/Renamed.cpp" bash "$layout_hook" --since-pin

# Require a diagnostic for every path, even with the passing glob match
# ab_test.cpp next to a[b]_test.cpp. Git quotes several of these without -z.
layout_cxx=(cxx/src/PrintMessage.cpp cxx/src/print.cc scripts/helper.cpp
  cxx/src/Upper.cpp cxx/src/readData.cpp cxx/src/print_Message.hpp
  cxx/src_gen/gen.cpp cxx/test_support/help.hpp cxx/fortran/x.cpp
  cxx/src/print.cxx cxx/src/grid.hh cxx/src/grid.ipp cxx/src/grid.inl
  cxx/src/grid.CpP cxx/test/grid.HPP scripts/helper.CC
  cxx/src/2d.cpp cxx/src/print_.cpp cxx/src/a__b.hpp cxx/src/_a.hpp
  cxx/src/grid_网.cpp 'cxx/test/a[b]_test.cpp' 'cxx/test/a\b_test.cpp'
  'cxx/test/a*_test.cpp' 'cxx/test/a?_test.cpp' 'cxx/src/a b.cpp'
  'cxx/test/a[b]/grid_test.cpp' 'cxx/test/a b/grid_test.cpp' $'cxx/test/a\tb/grid_test.cpp')
layout_fortran=(cxx/src/foo.F cxx/test/foo.F scripts/foo.F scripts/foo.f90
  scripts/grid.f scripts/grid.F90 cxx/src/foo.h scripts/foo.h pkg_extra/foo.F)
layout_errors=""
for layout_file in "${layout_cxx[@]}" "${layout_fortran[@]}" $'cxx/test/a\nb_test.cpp'; do
  mkdir -p "${layout_file%/*}" && touch "$layout_file" || exit 1
done
touch cxx/test/ab_test.cpp
for layout_file in "${layout_cxx[@]}"; do
  layout_errors+="$layout_file  C++: expected snake_case .cpp or .hpp under cxx/src or cxx/test"$'\n'
done
for layout_file in "${layout_fortran[@]}"; do
  layout_errors+="$layout_file  Fortran: expected under cxx/fortran"$'\n'
done
layout_errors+='cxx/test/a\nb_test.cpp  C++: expected snake_case'
expect_exact "layout: untracked paths are literal and readable" 1 "$layout_errors" bash "$layout_hook" --since-pin
git add -A || exit 1
expect_exact "layout: staged paths are literal and readable" 1 "$layout_errors" bash "$layout_hook"
expect_reject "layout: pre-commit stops at the misplaced header" "cxx/src/foo.h  Fortran" bash .git-hooks/pre-commit

printf 'broken index\n' > "$tmp/broken-index"
for layout_mode in '' --since-pin; do
  expect_exact "layout: git failure ${layout_mode:-staged}" 2 "index" \
    env GIT_INDEX_FILE="$tmp/broken-index" bash "$layout_hook" ${layout_mode:+"$layout_mode"}
done
cp constraints.yaml "$tmp/layout.yaml" || exit 1
rewrite_constraint '^  cxx_root: .*$' '  cxx_root: "cxx/"'
expect_exact "layout: trailing slash in root" 2 "cxx_root" bash "$layout_hook" cxx/src/print.cpp
rewrite_constraint '^  cxx_root: .*$' '  cxx_root: "framework"'
expect_exact "layout: alternate root" 0 "2 paths checked" \
  bash "$layout_hook" framework/src/print.cpp framework/fortran/foo.h
expect_exact "layout: previous root no longer accepted" 1 "framework/src
framework/fortran" bash "$layout_hook" cxx/src/print.cpp cxx/fortran/foo.h
rewrite_constraint '^  cxx_source_extensions: .*$' '  cxx_source_extensions: [cpp, hpp, tpp]'
expect_exact "layout: additional C++ extension recognized" 1 "framework/src/grid.tpp" \
  bash "$layout_hook" framework/src/grid.tpp
rewrite_constraint '^  cxx_source_extensions: .*$' '  cxx_source_extensions: [cpp, hpp, .]'
expect_exact "layout: extension is literal, never a pattern" 2 "cxx_source_extensions" \
  bash "$layout_hook" scripts/build.C
rewrite_constraint '^  cxx_source_extensions: .*$' '  cxx_source_extensions: [hpp]'
expect_exact "layout: detectors must cover every allowed extension" 2 "cxx_source_extensions" \
  bash "$layout_hook" scripts/bad.cpp
rewrite_constraint '^  cxx_source_extensions: .*$' ''
expect_exact "layout: missing C++ extensions" 2 "cxx_source_extensions" bash "$layout_hook" framework/src/x.cpp
sed -e 's/^    fortran_dir: .*/    fortran_dir: glue/' \
    -e 's/^    fortran_sources: .*/    fortran_sources: [f, f90, f95]/' \
    -e 's/^    cxx_test_dir: .*/    cxx_test_dir: tests/' "$tmp/layout.yaml" > constraints.yaml
expect_exact "layout: configured directories and Fortran extensions" 1 "cxx/test/a.cpp
cxx/tests
scripts/foo.F95
cxx/glue" bash "$layout_hook" cxx/test/a.cpp scripts/foo.F95
cd "$fx" || exit 1
