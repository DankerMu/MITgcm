#!/usr/bin/env bash
# frozen: the trees in refactor_contract.oracle.frozen_paths are byte-identical
# to the oracle pin, except the files in refactor_contract.oracle.interop_allowlist.
# These trees are the oracle source and the retained Fortran kernels: a change
# here alters the standard answer or the kernel numerics.
set -u
. "$(dirname "$0")/lib.sh"

pin=$(constraint refactor_contract.oracle.pin) || exit 2
paths=$(constraint refactor_contract.oracle.frozen_paths) || exit 2
allow=$(constraint refactor_contract.oracle.interop_allowlist) || exit 2

if [ -z "$paths" ]; then
  echo "frozen: refactor_contract.oracle.frozen_paths is empty — nothing would be checked" >&2
  exit 2
fi
if ! git -C "$ROOT" cat-file -e "$pin^{commit}" 2>/dev/null; then
  echo "frozen: oracle pin \"$pin\" is not in this clone — fetch full history (git fetch --unshallow)" >&2
  exit 2
fi

is_allowed() {
  [ -n "$allow" ] && printf '%s\n' "$allow" | grep -Fxq -- "$1"
}

violations=""
# Allowlist hygiene: an entry whose target is gone is a stale exemption.
if [ -n "$allow" ]; then
  while IFS= read -r entry; do
    if [ ! -e "$ROOT/$entry" ]; then
      violations="${violations}  $entry  allowlisted but missing (renamed or removed? update the list in the same change)
"
    fi
  done <<EOF
$allow
EOF
fi

# Tracked changes against the pin (committed, staged or unstaged), then new
# untracked files. --no-renames reports a move as a delete plus an add, so the
# path leaving the pin is listed too. Frozen paths hold no spaces.
# shellcheck disable=SC2046  # intended: one argument per frozen path
changed=$(cd "$ROOT" && {
  git diff --no-renames --name-status "$pin" -- $(printf '%s ' $paths)
  git ls-files --others --exclude-standard -- $(printf '%s ' $paths) | sed 's/^/A	/'
})
if [ -n "$changed" ]; then
  while IFS='	' read -r status file; do
    [ -n "$file" ] || continue
    if is_allowed "$file"; then
      continue
    fi
    violations="${violations}  $file  status \"$status\" against oracle pin ${pin:0:9}
"
  done <<EOF
$changed
EOF
fi

if [ -n "$violations" ]; then
  {
    echo "frozen: paths that differ from the oracle pin:"
    printf '%s' "$violations"
    echo "  fix: revert the change. Interop glue goes into refactor_contract.oracle.interop_allowlist,"
    echo "       an upstream sync moves refactor_contract.oracle.pin; both need the owner's review."
  } >&2
  exit 1
fi
echo "frozen: $(printf '%s ' $paths)identical to oracle pin ${pin:0:9}."
