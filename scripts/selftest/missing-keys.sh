# shellcheck shell=bash disable=SC2154  # sourced by scripts/test-guardrails.sh
# A guard must stop at the missing key. Invoke it directly (make turns any
# failure into 2) and match the entire diagnostic: if it continues, a later
# failure, e.g. an empty pin, can also return 2.
expect_missing_keys() {
  local script=$1 key root message mode saved="$tmp/guard-keys.yaml"
  shift
  root=$(git rev-parse --show-toplevel) || exit 1
  cp constraints.yaml "$saved" || exit 1
  for key do
    # These settings are two-space-indented maps. Rename only the requested
    # leaf, keeping its children and unrelated keys named "value" or "paths".
    awk -v key="$key" '
      /^ *[a-zA-Z0-9_]+:/ {
        indent = match($0, /[^ ]/) - 1
        path[indent + 2] = path[indent] substr($1, 1, length($1) - 1) "."
        if (path[indent + 2] == key ".") {
          sub(/:/, "_omitted:")
          changed++
        }
      }
      { print }
      END { exit changed != 1 }
    ' "$saved" > constraints.yaml || { echo "FATAL: cannot isolate $key" >&2; exit 1; }
    mode=
    case "$script:$key" in
      *check-naming.sh:*.pin|*check-private-names.sh:*.pin)
        expect_accept "missing key: $script staged mode needs no pin" bash "$script"
        mode=--since-pin ;;
    esac
    if [ "${script##*/}" = check-private-names.sh ]; then
      message="private-names: cannot read $key from constraints.yaml"
    else
      message="constraint: path not found in $root/constraints.yaml: \"$key\""
    fi
    expect_exact "missing key: $script $key" 2 "==$message" bash "$script" ${mode:+"$mode"}
    cp "$saved" constraints.yaml && cmp "$saved" constraints.yaml || exit 1
  done
}

# The tidy and glue guards use this same assertion in their own fixtures
# with real translation units and tracked glue respectively.
guard_key_cases() {
  local guards=scripts/guards
  expect_missing_keys .git-hooks/check-naming.sh \
    code_canonicality.forbidden_suffixes.patterns code_canonicality.scratchpad_directories.paths \
    code_canonicality.upstream_owned_roots.paths stack.cxx_root stack.cxx_source_extensions \
    stack.source_layout.{cxx_source_dir,cxx_test_dir,fortran_dir,cxx_stem_pattern,cxx_extensions} \
    stack.source_layout.{fortran_sources,fortran_headers} refactor_contract.oracle.pin
  expect_missing_keys "$guards/check-private-names.sh" \
    private_names.{settings_file,names_file} refactor_contract.oracle.pin
  expect_missing_keys "$guards/check-frozen.sh" refactor_contract.oracle.{pin,frozen_paths,interop_allowlist}
  expect_missing_keys "$guards/check-baseline.sh" size_limits.max_file_lines.value \
    baseline.{counts.size_violations,scope_roots,scope_pattern}
  expect_missing_keys "$guards/check-size.sh" size_limits.max_file_lines.value stack.cxx_root
  expect_missing_keys "$guards/check-test-pairing.sh" stack.cxx_root
  expect_missing_keys "$guards/check-complexity.sh" size_limits.max_complexity.value \
    stack.{cxx_root,cxx_source_extensions,tools.lizard}
  expect_missing_keys "$guards/check-duplicates.sh" anti_drift.duplicate_code_threshold_percent.value \
    stack.{cxx_root,cxx_source_extensions,tools.lizard}
  expect_missing_keys "$guards/check-format.sh" stack.{cxx_root,cxx_source_extensions,tools.clang_format}
  expect_missing_keys "$guards/check-coverage.sh" testing.min_line_coverage.value \
    stack.{cxx_root,cxx_source_extensions,tools.gcovr}
  local guard
  for guard in check-dead-code check-static run-tests; do
    expect_missing_keys "$guards/$guard.sh" stack.{cxx_root,cxx_source_extensions,cxx_standard}
  done
}
