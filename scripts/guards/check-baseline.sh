#!/usr/bin/env bash
# baseline: the number of legacy Fortran/C files over size_limits.max_file_lines
# equals the frozen ceiling baseline.counts.size_violations. More is new debt;
# fewer means the ceiling has slack that would silently refill.
set -u
. "$(dirname "$0")/lib.sh"

max=$(constraint size_limits.max_file_lines.value) || exit 2
ceiling=$(constraint baseline.counts.size_violations) || exit 2
roots=$(constraint baseline.scope_roots) || exit 2
pattern=$(constraint baseline.scope_pattern) || exit 2

# shellcheck disable=SC2046  # intended: one argument per scope root
files=$(cd "$ROOT" && git ls-files -- $(printf '%s ' $roots) | grep -E -- "$pattern" || true)
if [ -z "$files" ]; then
  echo "baseline: no file matches baseline.scope_roots and baseline.scope_pattern — nothing would be counted" >&2
  exit 2
fi

total=0
over=0
while IFS= read -r f; do
  [ -f "$ROOT/$f" ] || continue
  total=$((total + 1))
  lines=$(wc -l < "$ROOT/$f" | tr -d ' ')
  if [ "$lines" -gt "$max" ]; then
    over=$((over + 1))
  fi
done <<EOF
$files
EOF

if [ "$over" -ne "$ceiling" ]; then
  {
    echo "baseline: legacy files over $max lines do not match the frozen ceiling:"
    echo "  constraints.yaml baseline.counts.size_violations  expected \"$ceiling\", got \"$over\""
    if [ "$over" -gt "$ceiling" ]; then
      echo "  fix: remove the new oversized file. Raising the ceiling is a profile downgrade that needs the owner."
    else
      echo "  fix: lower baseline.counts.size_violations to $over in this change."
    fi
  } >&2
  exit 1
fi
echo "baseline: $total legacy files checked, $over over $max lines, equal to the ceiling."
