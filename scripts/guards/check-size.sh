#!/usr/bin/env bash
# size: every file under the C++ root stays within size_limits.max_file_lines.
set -u
. "$(dirname "$0")/lib.sh"

max=$(constraint size_limits.max_file_lines.value) || exit 2
root=$(constraint stack.cxx_root) || exit 2

files=$(cxx_files "$root")
if [ -z "$files" ]; then
  echo "size: no files under $root/ yet, 0 files checked."
  exit 0
fi

count=0
violations=""
while IFS= read -r f; do
  count=$((count + 1))
  lines=$(wc -l < "$ROOT/$f" | tr -d ' ')
  if [ "$lines" -gt "$max" ]; then
    violations="${violations}  $f  $lines lines exceeds \"$max\"
"
  fi
done <<EOF
$files
EOF

if [ -n "$violations" ]; then
  {
    echo "size: files over the $max-line limit:"
    printf '%s' "$violations"
    echo "  fix: split the file by responsibility; do not raise size_limits.max_file_lines in constraints.yaml."
  } >&2
  exit 1
fi
echo "size: $count files checked, all within $max lines."
