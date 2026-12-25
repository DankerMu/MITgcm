# shellcheck shell=bash disable=SC2154  # sourced by scripts/test-guardrails.sh
# Give the census its own index, Makefile inputs and AD lists. Empty sources
# suffice for the inventory, including the lower bounds on its size.
cp -R "$fx" "$tmp/glue" && cd "$tmp/glue" || exit 1
mkdir -p migration eesupp/inc pkg/{mnc,regrid,exch2} || exit 1
cp "$repo_root/migration/census.py" migration/ || exit 1
touch eesupp/src/ee{1..50}.F pkg/demo/kernel{1..1000}.F \
  model/src/{the_main_loop,ini_parms,set_parms,packages_boot,do_write_pickup}.F \
  eesupp/src/{main,eeset_parms,shared}.F eesupp/inc/{EEPARAMS.h,do_write_pickup.F} \
  pkg/demo/{shared.F,extra.F90,api.c} eesupp/src/{exch_xy_rx,exch_s3d_rx}.template \
  pkg/exch2/exch2_get_rx1.template pkg/mnc/mnc_cw_readwrite.template \
  pkg/regrid/regrid_scalar_out.template eesupp/src/eesupp_ad_diff.list || exit 1
echo the_main_loop.f > model/src/model_ad_diff.list
# Only RS appears here. The entire template, including RL, must stay Fortran.
echo exch_xy_rs.f > eesupp/src/exch_ad_diff.list
cat > eesupp/src/Makefile <<'RULES'
exch_xy_rl.F: exch_xy_rx.template
exch_xy_rs.F: exch_xy_rx.template
exch_s3d_rl.F: exch_s3d_rx.template
RULES
echo 'exch2_get_rl1.F:    exch2_get_rx1.template' > pkg/exch2/Makefile
echo 'MNC_CW_READWRITE_RL.F: mnc_cw_readwrite.template' > pkg/mnc/Makefile
echo 'regrid_scalar_out_RL.F: regrid_scalar_out.template' > pkg/regrid/Makefile
git add -f model eesupp pkg migration && git commit --quiet -m 'test(guards): seed the source inventory' || exit 1
rewrite_constraint '^    pin: .*$' "    pin: \"$(git rev-parse HEAD)\""
glue_guard=scripts/guards/check-glue-shadow.sh
glue_dir=cxx/fortran
expect_exact "glue: absent directory" 0 "0 files checked" make -s glue-shadow
mkdir -p "$glue_dir/io" cxx/fortran_extra
touch cxx/fortran_extra/packages.conf
expect_exact "glue: empty directory and sibling" 0 "0 files checked" bash "$glue_guard"
glue_rows=$'=api.c\tpkg/demo/api.c\t0\n=extra.F90\tpkg/demo/extra.F90\t0'
glue_rows+=$'\n=EEPARAMS.h\teesupp/inc/EEPARAMS.h\t0\n=ini_parms.F\tmodel/src/ini_parms.F\t0'
glue_rows+=$'\n=main.F\teesupp/src/main.F\t1\n=exch_s3d_rl.F\teesupp/src/exch_s3d_rx.template\t1'
glue_rows+=$'\n=shared.F\teesupp/src/shared.F\t1\n=shared.F\tpkg/demo/shared.F\t0'
expect_exact "glue: direct and generated names, readers and both origins" 0 "$glue_rows" make -s census-names

# The two mixed cases reverse the order of the allowed and protected rows.
glue_sources=(model/src/the_main_loop.F eesupp/src/eeset_parms.F eesupp/inc/EEPARAMS.h
  eesupp/src/exch_xy_rx.template pkg/exch2/exch2_get_rx1.template
  pkg/mnc/mnc_cw_readwrite.template pkg/regrid/regrid_scalar_out.template
  pkg/demo/shared.F eesupp/inc/do_write_pickup.F)
glue_files=(the_main_loop.F eeset_parms.F EEPARAMS.h exch_xy_rl.F exch2_get_rl1.F
  MNC_CW_READWRITE_RL.F regrid_scalar_out_RL.F shared.F do_write_pickup.F)
for i in "${!glue_sources[@]}"; do
  glue_file="$glue_dir/${glue_files[$i]}"
  touch "$glue_file" && git add "$glue_file" || exit 1
  expect_exact "glue: staged $glue_file" 1 "$glue_file shadows ${glue_sources[$i]}" bash "$glue_guard" --staged
  git rm -qf "$glue_file" || exit 1
done
for ext in packages.conf other.F90 small.f bad.H; do
  touch "$glue_dir/$ext"
  expect_exact "glue: disallowed $ext" 1 "$glue_dir/$ext: only .F and .h" bash "$glue_guard"
  rm "$glue_dir/$ext"
done
touch "$glue_dir/packages.conf" && git add "$glue_dir/packages.conf" || exit 1
expect_reject "glue: staged packages.conf in commit hook" \
  "$glue_dir/packages.conf: only .F and .h files allowed" bash .git-hooks/pre-commit
git rm -qf "$glue_dir/packages.conf" || exit 1
touch "$glue_dir"/{main.F,exch_s3d_rl.F,bridge.F,SIZE.h} "$glue_dir/io/网 格.h"
git add "$glue_dir" || exit 1
expect_exact "glue: ported source and template, new file and experiment-only name" 0 \
  "glue-shadow: 5 files checked" bash .git-hooks/pre-commit
git commit --quiet -m 'test(guards): track legal glue' || exit 1
expect_exact "glue: tracked legal files" 0 "5 files checked" make -s glue-shadow
glue_file="$glue_dir/io/the_main_loop.F"
touch "$glue_file"
expect_exact "glue: untracked collision is outside the index" 0 "5 files checked" bash "$glue_guard" --staged
expect_reject "glue: untracked collision in make check" "$glue_file shadows model/src/the_main_loop.F" make -s check
git add "$glue_file" && rm "$glue_file" || exit 1
expect_reject "glue: index-only collision in commit hook" "$glue_file shadows model/src/the_main_loop.F" bash .git-hooks/pre-commit
git rm -qf "$glue_file" "$glue_dir/bridge.F" || exit 1
expect_exact "glue: staged removal" 0 "4 files checked" bash "$glue_guard" --staged
printf 'invalid index\n' > "$tmp/glue-index"
expect_exact "glue: unreadable index" 2 "git ls-files" env GIT_INDEX_FILE="$tmp/glue-index" bash "$glue_guard"
expect_missing_keys "$glue_guard" stack.cxx_root stack.source_layout.fortran_dir code_canonicality.glue_shadow.extensions
cp constraints.yaml "$tmp/glue.yaml"
sed 's/^    extensions: .*/    extensions: []/' "$tmp/glue.yaml" > constraints.yaml
expect_exact "glue: empty extension list" 2 "invalid glue_shadow.extensions" bash "$glue_guard"
cp "$tmp/glue.yaml" constraints.yaml
rewrite_constraint '^    fortran_dir: .*$' '    fortran_dir: ../mods'
expect_exact "glue: invalid directory" 2 "invalid C++ root or Fortran directory" bash "$glue_guard"
cp "$tmp/glue.yaml" constraints.yaml
rewrite_constraint '^  cxx_root: .*$' '  cxx_root: framework'
rewrite_constraint '^    fortran_dir: .*$' '    fortran_dir: mods'
mkdir -p 'framework/mods/网 格'
touch 'framework/mods/网 格/EEPARAMS.h'
expect_exact "glue: configured root and directory" 1 \
  'framework/mods/网 格/EEPARAMS.h shadows eesupp/inc/EEPARAMS.h' bash "$glue_guard"
cp "$tmp/glue.yaml" constraints.yaml

# Damage real inputs, then the producer's output stream. No error may look
# like a clean table even with only legal glue files in the checkout.
: > pkg/mnc/Makefile
expect_exact "glue: missing template rule" 2 "no rule for mnc_cw_readwrite.template" bash "$glue_guard"
git restore pkg/mnc/Makefile || exit 1
: > migration/census.py
expect_exact "glue: empty name table" 2 "empty or incomplete census" bash "$glue_guard"
echo 'print("bad row")' > migration/census.py
expect_exact "glue: damaged row" 2 "invalid census row" bash "$glue_guard"
printf '%s\n' 'print("main.F\teesupp/src/main.F\tyes")' > migration/census.py
expect_exact "glue: unknown classification" 2 "invalid census row" bash "$glue_guard"
printf '%s\n' 'print("main.F\teesupp/src/other.F\t1")' > migration/census.py
expect_exact "glue: mismatched origin" 2 "invalid census row" bash "$glue_guard"
printf '%s\n' 'print("main.F\teesupp/src/main.F\t1")' 'raise SystemExit(1)' > migration/census.py
expect_exact "glue: producer failed after partial output" 2 "cannot run source census" bash "$glue_guard"

# setup changes Git configuration. Test both a clone without remotes and a
# local upstream, starting fresh so a previous setup cannot mask a failure.
mkdir "$tmp/glue-tools" && git init --quiet --bare "$tmp/glue-upstream" || exit 1
glue_tool_case() {
  local target=$1 label=$2 status=$3 detail=$4 dir upstream
  for upstream in no yes; do
    dir=$(mktemp -d "$tmp/glue-setup.XXXXXX") || exit 1
    git init --quiet "$dir" && cp "$repo_root/Makefile" "$dir/" || exit 1
    if [ "$upstream" = yes ]; then
      git -C "$dir" remote add upstream "$tmp/glue-upstream" || exit 1
      label="$label with local upstream"
    fi
    expect_exact "$label" "$status" "$detail" env PATH="$tmp/glue-tools" "$(command -v make)" -s -C "$dir" "$target"
    [ "$target" = setup ] || return 0
  done
  expect_exact "$label hooks" 0 '==.git-hooks' git -C "$dir" config --local --get-all core.hooksPath
  expect_exact "$label push disabled" 0 '==DISABLED' git -C "$dir" remote get-url --push --all upstream
  expect_exact "$label fetch unchanged" 0 "==$tmp/glue-upstream" git -C "$dir" remote get-url --all upstream
}
for tool in git python3 uvx cppcheck gitleaks cpp gfortran; do
  ln -s "$(command -v "$tool")" "$tmp/glue-tools/$tool" || exit 1
done
glue_tool_case setup "glue: setup requires uv even with uvx" 2 '=setup: missing tool "uv"'
ln -s "$(command -v uv)" "$tmp/glue-tools/uv" || exit 1
glue_tool_case setup "glue: setup accepts all required tools" 0 '=setup: done.'
for tool in cpp gfortran; do
  mv "$tmp/glue-tools/$tool" "$tmp/glue-tools/absent" || exit 1
  for action in setup test-guardrails; do
    glue_tool_case "$action" "OpenMP fixture: $action requires $tool" 2 "=$action: missing tool \"$tool\""
  done
  mv "$tmp/glue-tools/absent" "$tmp/glue-tools/$tool" || exit 1
done
mv "$tmp/glue-tools/gfortran" "$tmp/glue-tools/unsupported" || exit 1
printf '#!/bin/sh\nexit 1\n' > "$tmp/glue-tools/gfortran"
chmod +x "$tmp/glue-tools/gfortran"
for action in setup test-guardrails; do
  glue_tool_case "$action" "OpenMP fixture: $action checks compiler support" 2 "=$action: gfortran with -fopenmp is required"
done
cd "$fx" || exit 1
