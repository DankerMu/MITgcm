#!/usr/bin/env bash
# format: every C++ source matches .clang-format. Read-only; `--fix` rewrites.
set -u
. "$(dirname "$0")/lib.sh"

mode=check
if [ "${1:-}" = "--fix" ]; then
  mode=fix
elif [ "$#" -gt 0 ]; then
  echo "usage: check-format.sh [--fix]" >&2
  exit 2
fi

root=$(constraint stack.cxx_root) || exit 2
exts=$(constraint stack.cxx_source_extensions) || exit 2
version=$(constraint stack.tools.clang_format) || exit 2

files=$(cxx_sources "$root" "$exts")
if [ -z "$files" ]; then
  echo "format: no C++ sources under $root/ yet, 0 files checked."
  exit 0
fi
need_tool format uvx "install uv (https://docs.astral.sh/uv/), then re-run"
count=$(printf '%s\n' "$files" | wc -l | tr -d ' ')

if [ "$mode" = fix ]; then
  (cd "$ROOT" && printf '%s\n' "$files" | tr '\n' '\0' |
    xargs -0 uvx --quiet "clang-format==$version" --style=file -i) || exit 2
  echo "format: $count files rewritten in place."
  exit 0
fi

out=$(cd "$ROOT" && printf '%s\n' "$files" | tr '\n' '\0' |
  xargs -0 uvx --quiet "clang-format==$version" --style=file --dry-run --Werror 2>&1)
rc=$?

unformatted=$(printf '%s\n' "$out" | grep -F 'clang-format-violations' |
  sed -E 's/^([^:]+):([0-9]+):.*/\1:\2  not formatted per .clang-format/' | sort -u || true)
if [ -n "$unformatted" ]; then
  {
    echo "format: lines that differ from clang-format output:"
    printf '%s\n' "$unformatted" | indent
    echo "  fix: run 'make fmt' and commit the result."
  } >&2
  exit 1
fi
if [ "$rc" -ne 0 ]; then
  {
    echo "format: clang-format failed (exit $rc):"
    printf '%s\n' "$out" | indent
  } >&2
  exit 2
fi
echo "format: $count files checked, all match .clang-format."
