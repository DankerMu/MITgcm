# shellcheck shell=bash disable=SC2154  # sourced by job.sh in a single comparison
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

select_build() {
  if [ "$MODE" = compare ]; then
    hybrid_settings < "$harness/hybrid.pin" || give_up "invalid hybrid settings"
    build_kind=$(candidate_kind) || give_up "could not check out the candidate $CAND"
  fi
}

select_driver() {
  if [ "$build_kind" != hybrid ] || [ "$1" != "$work/cand" ] || [ "${2##*/}" = build_cpl ]; then return 0; fi
  if [ ! -f "$1/$recipe" ] || [ ! -x "$1/$recipe" ] || [ -L "$1/$recipe" ]; then
    build_problem="missing hybrid recipe $recipe"
  elif ! candidate_kind "$1" >/dev/null; then
    build_problem="missing hybrid source"
  elif [ -L "$2" ] || ! rm -f "$2/genmake.out" "$2/mitgcmuv"; then
    build_problem="cannot clear hybrid build products"
  else
    # shellcheck disable=SC2034  # build_component uses both outputs in job.sh.
    driver="$1/$recipe" units="$2.hybrid"
    return 0
  fi
  return 1
}

check_hybrid() {
  local exe="$1/mitgcmuv" log="$1/genmake.out" packages=0
  build_problem=$(check_packages "$log") || packages=$?
  if [ "$packages" -ne 1 ] && [ "$2" -ne 0 ]; then
    build_problem="hybrid recipe failed (exit $2)"
  elif [ "$packages" -eq 0 ]; then
    if [ -f "$exe" ] && [ ! -L "$exe" ] && [ -x "$exe" ] && (
      set -o pipefail
      nm --defined-only "$exe" | awk -v entry="$entry_symbol" '
        NF == 3 && $1 ~ /^[a-fA-F0-9]+$/ && $2 ~ /^[TW]$/ && $3 == entry { found=1 }
        END { exit !found }'
    ); then return 0; fi
    # shellcheck disable=SC2034  # build_once records this reason for every input.
    build_problem="missing entry symbol $entry_symbol"
  fi
  if [ "$packages" -ne 2 ]; then tail -n 15 "$log" 2>/dev/null | sed 's/^/  /' >&2; fi
  return 1
}
