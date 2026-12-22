#!/usr/bin/env bash
# static: cppcheck reports no error, warning, portability or performance finding
# in the C++ sources. Stands in for clang-tidy/CodeQL until a C++ build target
# exists (constraints.yaml strictness_profile.downgrades, control "sast").
set -u
. "$(dirname "$0")/lib.sh"

root=$(constraint stack.cxx_root) || exit 2
exts=$(constraint stack.cxx_source_extensions) || exit 2
standard=$(constraint stack.cxx_standard) || exit 2

files=$(cxx_sources "$root" "$exts")
if [ -z "$files" ]; then
  echo "static: no C++ sources under $root/ yet, 0 files checked."
  exit 0
fi
need_tool static cppcheck "install cppcheck (brew install cppcheck / apt-get install cppcheck)"

count=$(printf '%s\n' "$files" | wc -l | tr -d ' ')
out=$(cd "$ROOT" && printf '%s\n' "$files" | tr '\n' '\0' |
  xargs -0 cppcheck --enable=warning,portability,performance --language=c++ "--std=$standard" \
    --quiet --inline-suppr --error-exitcode=1 '--template={file}:{line}  {message} [{id}]' 2>&1)
rc=$?

findings=$(printf '%s\n' "$out" | grep -E '\[[A-Za-z0-9_]+\]$' || true)
if [ -n "$findings" ]; then
  {
    echo "static: cppcheck findings:"
    printf '%s\n' "$findings" | indent
    echo "  fix: correct the code; an inline cppcheck-suppress needs a reason on the same line."
  } >&2
  exit 1
fi
if [ "$rc" -ne 0 ]; then
  {
    echo "static: cppcheck failed (exit $rc):"
    printf '%s\n' "$out" | indent
  } >&2
  exit 2
fi
echo "static: $count files checked, no cppcheck findings."
