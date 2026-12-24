# shellcheck shell=bash disable=SC2154  # sourced by scripts/test-guardrails.sh
# Keep staged changes, configuration edits and deleted files in a separate
# fixture. Run the guard directly where make would hide the 1 / 2 distinction.
cp -R "$fx" "$tmp/tidy" && cd "$tmp/tidy" || exit 1
tidy_guard=scripts/guards/check-tidy.sh
expect_exact "tidy: empty tree" 0 "0 files checked" make -s tidy
mkdir -p cxx/src/io cxx/test/io cxx/fortran
cp "$repo_root/cxx/test/check.hpp" cxx/test/ || exit 1
expect_exact "tidy: test harness only" 0 "0 files checked" make -s tidy
printf 'bad index\n' > "$tmp/tidy-index"
expect_exact "tidy: unreadable file list" 2 "index" \
  env GIT_INDEX_FILE="$tmp/tidy-index" bash "$tidy_guard"

# The deleted file sorts last, so it also exercises pipefail on discovery.
tidy_source=cxx/src/io/grid.cpp
tidy_test=cxx/test/io/grid_test.cpp
echo 'C     fixed form header' > cxx/fortran/grid.h
cp cxx/fortran/grid.h "$tmp/grid.h"
echo 'void IgnoredUpstream();' > pkg/demo/ignored.cpp
echo 'void UpstreamC();' > pkg/demo/include.h
echo 'void DeletedFile();' > cxx/test/removed.cpp
cat > cxx/src/grid.hpp <<'CPP'
#include <optional>
static_assert(__cplusplus == 201703L);
struct GridCell { std::optional<int> tile_id; };
using GridIndex = int;
GridIndex read_tile(const GridCell &cell);
CPP
cat > "$tidy_source" <<'CPP'
#include "grid.hpp"
#include "../../../pkg/demo/include.h"
GridIndex read_tile(const GridCell &cell) { return cell.tile_id.value_or(0); }
CPP
cat > "$tidy_test" <<'CPP'
#include "check.hpp"
#include "grid.hpp"
TEST(read_tile) { CHECK(read_tile({42}) == 42); }
CPP
git add "$tidy_source" cxx/test/removed.cpp || exit 1
rm cxx/test/removed.cpp
tidy_clean() {
  make -s tidy && cmp "$tmp/grid.h" cxx/fortran/grid.h
}
expect_exact "tidy: clean source, test and both headers, Fortran header unchanged" 0 \
  "tidy: 4 files checked" tidy_clean
rm cxx/test/check.hpp cxx/src/grid.hpp "$tidy_test"
cat > "$tidy_source" <<'CPP'
extern "C" void read_grid_() {}
extern "C" { void write_grid_2_(); }
CPP
expect_exact "tidy: Fortran definition and declaration" 0 "tidy: 1 files checked" make -s tidy

# Each category must fail on its own, even when a nested config omits it.
echo "Checks: '-*,modernize-use-nullptr'" > cxx/src/io/.clang-tidy
echo 'struct grid_cell {};' > "$tidy_source"
expect_exact "tidy: type" 1 "invalid case style for struct 'grid_cell'" bash "$tidy_guard"
echo 'int tileCount;' > "$tidy_source"
expect_exact "tidy: variable" 1 "invalid case style for variable 'tileCount'" bash "$tidy_guard"
echo 'void readGrid() {}' > "$tidy_source"
expect_reject "tidy: function via make" "invalid case style for function 'readGrid'" make -s tidy
echo 'void cpp_only_() {}' > "$tidy_source"
expect_exact "tidy: only C linkage permits the suffix" 1 "custom-fortran-linkage
cpp_only_" bash "$tidy_guard"
echo 'extern "C" void BadEntry_();' > "$tidy_source"
expect_exact "tidy: mixed-case C name" 1 "invalid case style for function 'BadEntry_'" bash "$tidy_guard"
echo 'int *pointer = 0;' > "$tidy_source"
expect_exact "tidy: other warnings block" 1 "modernize-use-nullptr" bash "$tidy_guard"
echo 'int value = ;' > "$tidy_source"
expect_exact "tidy: parse error" 1 "clang-diagnostic-error" bash "$tidy_guard"
cat > "$tidy_source" <<'CPP'
class bad_class { int BadField; void RunNow(int BadArg); };
union bad_union {};
enum class bad_enum {};
typedef int bad_typedef;
using bad_alias = int;
struct bad_forward;
template<typename bad_type, int BadSize, template<typename> class bad_template> struct Grid {};
int bad__separator;
CPP
expect_exact "tidy: types, members, parameters and reserved names" 1 "'bad_class'
'BadField'
'RunNow'
'BadArg'
'bad_union'
'bad_enum'
'bad_typedef'
'bad_alias'
'bad_type'
'BadSize'
'bad_template'
custom-forward-type
bad_forward
'bad__separator'" bash "$tidy_guard"

echo 'int value;' > "$tidy_source"
echo 'void BrokenTest();' > "$tidy_test"
expect_exact "tidy: nested untracked test" 1 "'BrokenTest'" bash "$tidy_guard"
rm "$tidy_test"
echo 'int UnusedHeader;' > cxx/src/standalone.hpp
expect_exact "tidy: unreferenced header" 1 "'UnusedHeader'" bash "$tidy_guard"
echo '#ifdef GRID_TEST
int IncludedHeader;
#endif' > cxx/src/standalone.hpp
echo '#define GRID_TEST
#include "standalone.hpp"' > "$tidy_source"
expect_exact "tidy: diagnostic only visible through an include" 1 "'IncludedHeader'" bash "$tidy_guard"
rm cxx/src/standalone.hpp

# All three names end in header.hpp. Only one resolves inside the C++ tree,
# even though an upstream subtree has exactly the same cxx/src suffix.
mkdir -p cxx/src/parts pkg/demo/cxx/src/parts
echo 'int BadUpstream;' > pkg/demo/header.hpp
echo 'int BadNestedUpstream;' > pkg/demo/cxx/src/parts/header.hpp
echo '#ifdef GRID_TEST
int HiddenProject;
#endif' > cxx/src/parts/header.hpp
cat > "$tidy_source" <<'CPP'
#include "../../../pkg/demo/header.hpp"
#include "../../../pkg/demo/cxx/src/parts/header.hpp"
#include "../parts/header.hpp"
CPP
expect_exact "tidy: relative includes outside the C++ root" 0 "2 files checked" make -s tidy
echo '#define GRID_TEST
#include "../parts/header.hpp"' > "$tidy_source"
expect_exact "tidy: relative include inside the C++ root" 1 "cxx/src/parts/header.hpp:
'HiddenProject'" bash "$tidy_guard"
echo '#error broken_upstream' > pkg/demo/header.hpp
echo '#include "../../../pkg/demo/header.hpp"' > "$tidy_source"
expect_exact "tidy: compiler errors in excluded headers still fail" 1 "broken_upstream
clang-diagnostic-error" bash "$tidy_guard"
echo 'int value;' > "$tidy_source"

# A missing pin must not select the latest version, nor may a tool failure
# turn into success. Replace only the external runner for the argument check.
expect_exact "tidy: missing uvx" 2 'required tool "uvx"' env PATH=/usr/bin:/bin bash "$tidy_guard"
mkdir "$tmp/tidy-bin"
cat > "$tmp/tidy-bin/uvx" <<'SH'
#!/bin/bash
echo "uvx $*" >&2
exit 37
SH
chmod +x "$tmp/tidy-bin/uvx"
cp constraints.yaml "$tmp/tidy.yaml"
sed 's/^    clang_tidy: .*/    clang_tidy: "41.42.43"/' "$tmp/tidy.yaml" > constraints.yaml
expect_exact "tidy: pinned tool failure" 2 "clang-tidy==41.42.43" \
  env PATH="$tmp/tidy-bin:$PATH" bash "$tidy_guard"
for tidy_key in cxx_root cxx_standard cxx_source_extensions cxx_source_dir cxx_test_dir clang_tidy; do
  sed "/^  *$tidy_key: /d" "$tmp/tidy.yaml" > constraints.yaml
  expect_exact "tidy: missing $tidy_key" 2 "path not found
$tidy_key" bash "$tidy_guard"
done
for tidy_ext in cpp hpp; do
  sed "s/^  cxx_source_extensions: .*/  cxx_source_extensions: [$tidy_ext]/" "$tmp/tidy.yaml" > constraints.yaml
  expect_exact "tidy: incomplete extensions ($tidy_ext alone)" 2 "invalid C++ settings" bash "$tidy_guard"
done
cp "$tmp/tidy.yaml" constraints.yaml
echo 'Checks: "-*,modernize-use-nullptr"' > .clang-tidy
expect_exact "tidy: no naming check" 2 "required check readability-identifier-naming" bash "$tidy_guard"
echo 'Checks: "-*,unknown-project-rule"' > .clang-tidy
expect_exact "tidy: unknown check" 2 "unknown-project-rule" bash "$tidy_guard"
rm .clang-tidy
expect_exact "tidy: missing config" 2 "missing or empty .clang-tidy" bash "$tidy_guard"
cd "$fx" || exit 1
