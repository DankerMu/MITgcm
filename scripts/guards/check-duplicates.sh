#!/usr/bin/env bash
# duplicates: the C++ duplicate rate stays within
# anti_drift.duplicate_code_threshold_percent.
set -u
. "$(dirname "$0")/lib.sh"

max=$(constraint anti_drift.duplicate_code_threshold_percent.value) || exit 2
root=$(constraint stack.cxx_root) || exit 2
exts=$(constraint stack.cxx_source_extensions) || exit 2
version=$(constraint stack.tools.lizard) || exit 2

files=$(cxx_sources "$root" "$exts")
if [ -z "$files" ]; then
  echo "duplicates: no C++ sources under $root/ yet, 0 files checked."
  exit 0
fi
need_tool duplicates uvx "install uv (https://docs.astral.sh/uv/), then re-run"

count=$(printf '%s\n' "$files" | wc -l | tr -d ' ')
# lizard exits 0 whatever the duplicate rate is, so the verdict comes from the
# rate it prints. -C/-L/-a are out of reach: complexity belongs to its own guard.
out=$(cd "$ROOT" && printf '%s\n' "$files" | tr '\n' '\0' |
  xargs -0 uvx --quiet "lizard==$version" -Eduplicate -C 100000 -L 100000 -a 1000 2>&1)

rate=$(printf '%s\n' "$out" | sed -n 's/^Total duplicate rate: \([0-9.]*\)%.*/\1/p' | tail -1)
if [ -z "$rate" ]; then
  {
    echo "duplicates: could not read \"Total duplicate rate\" from lizard output — extend the gate:"
    printf '%s\n' "$out" | tail -15 | indent
  } >&2
  exit 2
fi

if awk -v rate="$rate" -v max="$max" 'BEGIN { exit !(rate > max) }'; then
  {
    echo "duplicates: duplicate rate \"$rate%\" exceeds \"$max%\":"
    printf '%s\n' "$out" | sed -n '/^Duplicate block:/,/^\^\^\^/p' | grep -E '^[^-^D]' | indent
    echo "  fix: extract the shared code into one implementation; do not raise the threshold in constraints.yaml."
  } >&2
  exit 1
fi
echo "duplicates: $count files checked, duplicate rate $rate% within $max%."
