#!/usr/bin/env bash
# dead-code: no C++ function is defined and never used (cppcheck unusedFunction).
set -u
. "$(dirname "$0")/lib.sh"

root=$(constraint stack.cxx_root) || exit 2
exts=$(constraint stack.cxx_source_extensions) || exit 2
standard=$(constraint stack.cxx_standard) || exit 2

files=$(cxx_sources "$root" "$exts")
if [ -z "$files" ]; then
  echo "dead-code: no C++ sources under $root/ yet, 0 files checked."
  exit 0
fi
need_tool dead-code cppcheck "install cppcheck (brew install cppcheck / apt-get install cppcheck)"

count=$(printf '%s\n' "$files" | wc -l | tr -d ' ')
# No --error-exitcode: cppcheck's other findings belong to the static guard, so
# the verdict here is the presence of unusedFunction lines alone.
out=$(cd "$ROOT" && printf '%s\n' "$files" | tr '\n' '\0' |
  xargs -0 cppcheck --enable=unusedFunction --language=c++ "--std=$standard" --quiet \
    '--template={file}:{line}  {message} [{id}]' 2>&1)
rc=$?

unused=$(printf '%s\n' "$out" | grep -F '[unusedFunction]' || true)
if [ -n "$unused" ]; then
  {
    echo "dead-code: functions that are never used:"
    printf '%s\n' "$unused" | indent
    echo "  fix: wire the function up in this change or delete it; git keeps the history."
  } >&2
  exit 1
fi
if [ "$rc" -ne 0 ]; then
  {
    echo "dead-code: cppcheck failed (exit $rc):"
    printf '%s\n' "$out" | indent
  } >&2
  exit 2
fi
echo "dead-code: $count files checked, no unused functions."
