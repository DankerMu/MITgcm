#!/usr/bin/env bash
# .git-hooks/check-naming.sh — source layout, version/copy suffixes and scratch
# directories. See AGENTS.md § Code Canonicality.
#
#   check-naming.sh              staged added or renamed paths (pre-commit)
#   check-naming.sh --since-pin  every path added since the oracle pin, plus
#                                untracked files (make naming, CI)
#   check-naming.sh PATH...      repo-relative paths without .. components
#
# Rules come from constraints.yaml stack and code_canonicality. Paths under
# code_canonicality.upstream_owned_roots keep upstream names and are skipped.
# bash 3.2 compatible.
set -u
export LC_ALL=C # ASCII ranges in snake_case, even with a UTF-8 user locale.
# shellcheck source=scripts/guards/lib.sh
. "$(dirname "$0")/../scripts/guards/lib.sh"

required() {
  local value
  value=$(constraint "$1") || return 2
  if [ -z "$value" ]; then
    echo "naming: empty $1 in constraints.yaml" >&2
    return 2
  fi
  printf '%s' "$value"
}

directory() {
  local dir
  dir=$(required "$1") || return 2
  case "/$dir/" in
    *//*|*/./*|*/../*|*$'\n'*)
      echo "naming: $1 must be a relative directory without a trailing slash" >&2
      return 2 ;;
  esac
  printf '%s' "$dir"
}

extension_list() {
  local list ext
  list=$(required "$1") || return 2
  while IFS= read -r ext; do
    if [[ ! "$ext" =~ ^[[:alnum:]]+$ ]]; then
      echo "naming: $1 must contain bare extensions, got '$ext'" >&2
      return 2
    fi
  done <<< "$list"
  printf '%s' "$list"
}

suffixes=$(required code_canonicality.forbidden_suffixes.patterns) || exit 2
scratch=$(required code_canonicality.scratchpad_directories.paths) || exit 2
upstream=$(required code_canonicality.upstream_owned_roots.paths) || exit 2
root=$(directory stack.cxx_root) || exit 2
src="$root/$(directory stack.source_layout.cxx_source_dir)" || exit 2
test_dir="$root/$(directory stack.source_layout.cxx_test_dir)" || exit 2
glue="$root/$(directory stack.source_layout.fortran_dir)" || exit 2
stem_re=$(required stack.source_layout.cxx_stem_pattern) || exit 2
allowed=$(extension_list stack.source_layout.cxx_extensions) || exit 2
cxx=$(extension_list stack.cxx_source_extensions) || exit 2
sources=$(extension_list stack.source_layout.fortran_sources) || exit 2
headers=$(extension_list stack.source_layout.fortran_headers) || exit 2

join_alternatives() {
  printf '%s' "${1//$'\n'/|}"
}
SUFFIX_RE="($(join_alternatives "$suffixes"))(\\.|/|\$)"
SCRATCH_RE="(^|/)($(join_alternatives "$scratch"))(/|\$)"
UPSTREAM_RE="^($(join_alternatives "$upstream"))/"
ALLOWED_RE="\\.($(join_alternatives "$allowed"))\$"
CXX_RE="\\.($(join_alternatives "$cxx"))\$"
FORTRAN_RE="\\.($(join_alternatives "$sources"))\$"
HEADER_RE="\\.($(join_alternatives "$headers"))\$"

while IFS= read -r ext; do
  if [[ ! ".$ext" =~ $CXX_RE ]]; then
    echo "naming: stack.cxx_source_extensions does not cover allowed extension .$ext" >&2
    exit 2
  fi
done <<< "$allowed"

# Detection ignores case for source extensions, but C++ names and locations
# must match exactly. Keep .h separate from both source lists.
source_matches() {
  local status
  shopt -s nocasematch
  [[ "$1" =~ $2 ]]
  status=$?
  shopt -u nocasematch
  return "$status"
}

valid_cxx_path() {
  local base="${1##*/}"
  # The test runner splits its list on whitespace and expands shell globs.
  # A matching directory can hide a test even when its basename is valid.
  case "$1" in
    *[[:space:]]*|*'['*|*'?'*|*'*'*|*\\*) return 1 ;;
  esac
  [[ "$1" == "$src/"* || "$1" == "$test_dir/"* ]] &&
    [[ "$base" =~ $ALLOWED_RE && "${base%.*}" =~ $stem_re ]]
}

# A shell variable cannot hold a NUL. Collect the two git results before
# reading either one so a failure cannot look like an empty, clean tree.
# --no-renames lists every rename destination as an addition.
paths=$(mktemp "${TMPDIR:-/tmp}/naming.XXXXXX") || exit 2
trap 'rm -f "$paths"' EXIT
case "$#:${1:-}" in
  0:)
    git -C "$ROOT" diff --cached --name-only -z --no-renames --diff-filter=A -- > "$paths" || exit 2
    ;;
  1:--since-pin)
    pin=$(required refactor_contract.oracle.pin) || exit 2
    if ! git -C "$ROOT" cat-file -e "$pin^{commit}" 2>/dev/null; then
      echo "naming: oracle pin \"$pin\" is not in this clone — fetch full history (git fetch --unshallow)" >&2
      exit 2
    fi
    git -C "$ROOT" diff --name-only -z --no-renames --diff-filter=A "$pin" -- > "$paths" || exit 2
    git -C "$ROOT" ls-files -z --others --exclude-standard >> "$paths" || exit 2
    ;;
  *:-*)
    echo "usage: check-naming.sh [--since-pin | PATH...]" >&2
    exit 2
    ;;
  *)
    printf '%s\0' "$@" > "$paths" || exit 2
    ;;
esac

count=0
violations=""
while IFS= read -r -d '' f; do
  # Git supplies canonical paths. Reject a parent component in a direct
  # argument before trusting its upstream or source directory prefix.
  shown="${f//$'\n'/\\n}"
  if [[ "/$f/" == */../* ]]; then
    violations+="  $shown  parent directory component (..) in repository-relative path"$'\n'
    continue
  fi
  while [[ "$f" == ./* ]]; do f="${f#./}"; done
  [ -n "$f" ] || continue
  if [[ "$f" =~ $UPSTREAM_RE ]]; then
    continue
  fi
  count=$((count + 1))
  if [[ "$f" =~ $SUFFIX_RE ]]; then
    violations="${violations}  $shown  forbidden naming suffix
"
  fi
  if [[ "$f" =~ $SCRATCH_RE ]]; then
    violations="${violations}  $shown  scratchpad directory
"
  fi
  if [[ "$f" =~ $HEADER_RE ]] || source_matches "$f" "$FORTRAN_RE"; then
    if [[ "$f" != "$glue/"* ]]; then
      violations+="  $shown  Fortran: expected under $glue"$'\n'
    fi
  elif source_matches "$f" "$CXX_RE" && ! valid_cxx_path "$f"; then
    violations+="  $shown  C++: expected snake_case .${allowed//$'\n'/ or .} under $src or $test_dir"
    violations+=" (no whitespace, globs or backslashes in the path)"$'\n'
  fi
done < "$paths"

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
