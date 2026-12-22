#!/usr/bin/env bash
# .git-hooks/check-naming.sh — naming: no added path carries a version/copy
# suffix or sits in a scratchpad directory. See AGENTS.md § Code Canonicality.
#
#   check-naming.sh              staged added or renamed paths (pre-commit)
#   check-naming.sh --since-pin  every path added since the oracle pin, plus
#                                untracked files (make naming, CI)
#   check-naming.sh PATH...      the given paths
#
# Patterns come from constraints.yaml code_canonicality. Paths under
# code_canonicality.upstream_owned_roots keep upstream names and are skipped.
# bash 3.2 compatible.
set -u

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "naming: not inside a git work tree" >&2
  exit 2
}
constraint() {
  python3 "$ROOT/scripts/guards/constraint.py" --file "$ROOT/constraints.yaml" "$1"
}

suffixes=$(constraint code_canonicality.forbidden_suffixes.patterns) || exit 2
scratch=$(constraint code_canonicality.scratchpad_directories.paths) || exit 2
upstream=$(constraint code_canonicality.upstream_owned_roots.paths) || exit 2
if [ -z "$suffixes" ] || [ -z "$scratch" ]; then
  echo "naming: code_canonicality patterns are empty in constraints.yaml — nothing would be checked" >&2
  exit 2
fi

join_alternatives() {
  printf '%s' "$1" | tr '\n' '|' | sed 's/|$//'
}
SUFFIX_RE="($(join_alternatives "$suffixes"))(\\.|/|\$)"
SCRATCH_RE="(^|/)($(join_alternatives "$scratch"))(/|\$)"
UPSTREAM_RE="^($(join_alternatives "$upstream"))/"

case "${1:-}" in
  "")
    paths=$(cd "$ROOT" && git diff --cached --name-only --diff-filter=AR)
    ;;
  --since-pin)
    pin=$(constraint refactor_contract.oracle.pin) || exit 2
    if ! git -C "$ROOT" cat-file -e "$pin^{commit}" 2>/dev/null; then
      echo "naming: oracle pin \"$pin\" is not in this clone — fetch full history (git fetch --unshallow)" >&2
      exit 2
    fi
    paths=$(cd "$ROOT" && {
      git diff --name-only --diff-filter=AR "$pin"
      git ls-files --others --exclude-standard
    })
    ;;
  -*)
    echo "usage: check-naming.sh [--since-pin | PATH...]" >&2
    exit 2
    ;;
  *)
    paths=$(printf '%s\n' "$@")
    ;;
esac

count=0
violations=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  if [[ "$f" =~ $UPSTREAM_RE ]]; then
    continue
  fi
  count=$((count + 1))
  if [[ "$f" =~ $SUFFIX_RE ]]; then
    violations="${violations}  $f  forbidden naming suffix
"
  fi
  if [[ "$f" =~ $SCRATCH_RE ]]; then
    violations="${violations}  $f  scratchpad directory
"
  fi
done <<EOF
$paths
EOF

if [ -n "$violations" ]; then
  {
    echo "naming: paths that violate code canonicality:"
    printf '%s' "$violations"
    echo "  fix: refactoring? modify the original file and let git keep the history."
    echo "       a separate concept? give it a descriptive name. throwaway work? keep it outside the repo."
  } >&2
  exit 1
fi
echo "naming: $count paths checked, all conform."
