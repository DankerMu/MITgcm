#!/usr/bin/env bash
# tidy: diagnose the same C++17 code as the test compiler, without building
# the model or needing a compile database. Bash 3.2 compatible.
set -uo pipefail
# shellcheck source=scripts/guards/lib.sh
. "$(dirname "$0")/lib.sh"
cd "$ROOT" || exit 2

root=$(constraint stack.cxx_root) || exit 2
src=$(constraint stack.source_layout.cxx_source_dir) || exit 2
tests=$(constraint stack.source_layout.cxx_test_dir) || exit 2
standard=$(constraint stack.cxx_standard) || exit 2
extensions=$(constraint stack.cxx_source_extensions) || exit 2
version=$(constraint stack.tools.clang_tidy) || exit 2
pattern=$(cxx_source_pattern "$extensions") || exit 2
if [ -z "$root" ] || [ -z "$src" ] || [ -z "$tests" ] || [ -z "$standard" ] ||
    ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
    ! [[ .cpp =~ $pattern && .hpp =~ $pattern ]]; then
  echo "tidy: invalid C++ settings or clang_tidy version in constraints.yaml" >&2
  exit 2
fi
if [ ! -s .clang-tidy ]; then
  echo "tidy: missing or empty .clang-tidy" >&2
  exit 2
fi

# Check the producer's status before accepting an empty list. A pipeline or
# process substitution feeding the loop could otherwise hide a Git error.
scratch=$(mktemp "${TMPDIR:-/tmp}/tidy.XXXXXX") || exit 2
trap 'rm -f "$scratch"' EXIT
cxx_files "$root" -z > "$scratch" || exit 2
files=()
units=0
while IFS= read -r -d '' file; do
  [[ "$file" =~ $pattern ]] || continue
  files+=("$file")
  if [[ "$file" == *.cpp ]]; then units=$((units + 1)); fi
done < "$scratch"

need_tool tidy uvx "install uv (https://docs.astral.sh/uv/), then re-run"
tool=(uvx --quiet "clang-tidy==$version" --quiet --config-file=.clang-tidy)
# In the pinned release --verify-config recognizes only built-in checks.
# Register query-based checks afterwards and verify that they really loaded.
"${tool[@]}" --verify-config > /dev/null || exit 2
tool+=(--experimental-custom-checks '--checks=custom-*')
enabled=$("${tool[@]}" --list-checks) || exit 2
for check in readability-identifier-naming custom-fortran-linkage custom-forward-type; do
  if ! grep -qxE "[[:space:]]*$check" <<< "$enabled"; then
    echo "tidy: required check $check missing from .clang-tidy" >&2
    exit 2
  fi
done
if [ "$units" -eq 0 ]; then
  echo "tidy: no .cpp under $root/ yet, 0 files checked."
  exit 0
fi

# Analyze headers even when no translation unit currently includes them.
flags=(-x c++ "-std=$standard" -I "$root/$src" -I "$root/$tests")
if [ "$(uname -s)" = Darwin ]; then
  # The standalone wheel cannot locate the macOS C++ standard library.
  sdk=$(xcrun --sdk macosx --show-sdk-path) || exit 2
  flags+=(-isysroot "$sdk")
fi
# Clang otherwise filters the spelling of an include (cxx/src/../../pkg/...).
# Map the checkout to itself so LLVM removes dot components and supplies
# repo-relative names. A nested upstream cxx/ is not the root. The file list
# has been consumed, so reuse its storage for the virtual filesystem overlay.
cat > "$scratch" <<'YAML' || exit 2
version: 0
root-relative: cwd
roots:
  - type: directory-remap
    name: '.'
    external-contents: '.'
YAML
root_re=$(printf '%s\n' "$root" | sed 's/[][\\.^$*+?(){}|]/\\&/g') || exit 2
out=$("${tool[@]}" --vfsoverlay="$scratch" "--header-filter=^$root_re/.*$pattern" \
  "${files[@]}" -- "${flags[@]}" 2>&1)
rc=$?
if [ "$rc" -ne 0 ]; then
  {
    echo "tidy: clang-tidy exited $rc:"
    printf '%s\n' "$out" | indent
    echo "  fix: correct the reported diagnostics and re-run make tidy."
  } >&2
  if [ "$rc" -eq 1 ] && [[ "$out" == *": error:"* ]]; then exit 1; fi
  exit 2
fi
echo "tidy: ${#files[@]} files checked, no clang-tidy warnings."
