# shellcheck shell=bash disable=SC2154  # sourced by job.sh in a single comparison
# check_packages LOG — exit 1 names disabled packages, exit 2 means
# no usable generator log. They have different priority on recipe failure.
check_packages() {
  local disabled
  if [ ! -f "$1" ] || [ -L "$1" ] || [ ! -s "$1" ] ||
    ! disabled=$(LC_ALL=C awk -F '"' '
      /^[[:space:]]*Due to this failure, the "[^"]+" package is now DISABLED[.][[:space:]]*$/ {
        printf "%s%s", separator, $2
        separator = ", "
      }' "$1"); then
    echo "cannot read genmake.out"
    return 2
  fi
  if [ -n "$disabled" ]; then
    echo "genmake2 disabled packages: $disabled"
    return 1
  fi
}

# Select from the commit, not the export: export-ignore may hide a source.
# With a checkout argument also require every selected file to be present.
candidate_kind() (
  set -o pipefail
  shopt -s nocasematch
  local path kind=pure pattern="\.($extensions)$"
  git --git-dir="$DIR/repo.git" ls-tree -rz --name-only "$CAND" -- "$source_dir/" "$glue_dir/" | {
    while IFS= read -r -d '' path; do
      [[ $path =~ $pattern ]] || continue
      kind=hybrid
      if [ "$#" -gt 0 ]; then
        [ -f "$1/$path" ] && [ ! -L "$1/$path" ] || exit 1
      fi
    done
    echo "$kind"
  }
)

hybrid_settings() {
  read -r recipe entry_symbol source_dir glue_dir extensions &&
    [[ $recipe =~ ^[[:alnum:]_-]+/[[:alnum:]_.-]+\.sh$ && $entry_symbol =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ &&
       $extensions =~ ^[a-zA-Z0-9]+([|][a-zA-Z0-9]+)*$ &&
       $source_dir = "${recipe%/*}/"* && $glue_dir = "${recipe%/*}/"* ]]
}

prepare_hybrid() {
  if [ ! -f "$1/$recipe" ] || [ ! -x "$1/$recipe" ] || [ -L "$1/$recipe" ]; then
    build_problem="missing hybrid recipe $recipe"
  elif ! candidate_kind "$1" >/dev/null; then
    build_problem="missing hybrid source"
  elif [ -L "$2" ] || ! rm -f "$2/genmake.out" "$2/mitgcmuv"; then
    build_problem="cannot clear hybrid build products"
  else
    return 0
  fi
  return 1
}

check_hybrid() {
  local exe="$1/mitgcmuv"
  build_problem=$(check_packages "$1/genmake.out")
  [ "$?" -ne 1 ] || return 1
  if [ "$2" -ne 0 ]; then
    build_problem="hybrid recipe failed (exit $2)"
  elif [ -n "$build_problem" ]; then
    return 1
  elif [ ! -f "$exe" ] || [ -L "$exe" ] || [ ! -x "$exe" ] || ! (
    set -o pipefail
    nm --defined-only "$exe" | awk -v entry="$entry_symbol" '
      NF == 3 && $1 ~ /^[a-fA-F0-9]+$/ && $2 ~ /^[TW]$/ && $3 == entry { found=1 }
      END { exit !found }'
  ); then
    build_problem="missing entry symbol $entry_symbol"
  else
    return 0
  fi
  return 1
}
