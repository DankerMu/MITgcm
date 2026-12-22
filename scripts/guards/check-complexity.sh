#!/usr/bin/env bash
# complexity: every C++ function stays within size_limits.max_complexity (CCN).
set -u
. "$(dirname "$0")/lib.sh"

max=$(constraint size_limits.max_complexity.value) || exit 2
root=$(constraint stack.cxx_root) || exit 2
exts=$(constraint stack.cxx_source_extensions) || exit 2
version=$(constraint stack.tools.lizard) || exit 2

files=$(cxx_sources "$root" "$exts")
if [ -z "$files" ]; then
  echo "complexity: no C++ sources under $root/ yet, 0 files checked."
  exit 0
fi
need_tool complexity uvx "install uv (https://docs.astral.sh/uv/), then re-run"

count=$(printf '%s\n' "$files" | wc -l | tr -d ' ')
# -w prints one clang-style warning per offending function and exits non-zero.
# -L and -a are set out of reach so only CCN can raise a warning here.
out=$(cd "$ROOT" && printf '%s\n' "$files" | tr '\n' '\0' |
  xargs -0 uvx --quiet "lizard==$version" -w -C "$max" -L 100000 -a 1000 2>&1)
rc=$?

warnings=$(printf '%s\n' "$out" | grep ': warning: ' || true)
if [ -n "$warnings" ]; then
  {
    echo "complexity: functions over cyclomatic complexity \"$max\":"
    printf '%s\n' "$warnings" | sed -E 's/: warning: /  /' | indent
    echo "  fix: split the function; do not raise size_limits.max_complexity in constraints.yaml."
  } >&2
  exit 1
fi
if [ "$rc" -ne 0 ]; then
  {
    echo "complexity: lizard failed (exit $rc) without reporting a function:"
    printf '%s\n' "$out" | indent
  } >&2
  exit 2
fi
echo "complexity: $count files checked, all functions within CCN $max."
